# ---------------------------------------------------------------------------
# Meridian Weather - AWS infrastructure
# Default VPC -> Security Group -> IAM role (SSM) -> EC2 (Ubuntu 24.04)
# -> Elastic IP -> CloudWatch alarms (CPU, auto-recover on status failure)
# ---------------------------------------------------------------------------

data "aws_caller_identity" "current" {}

data "aws_vpc" "default" {
  default = true
}

# AWS-managed list of EC2 Instance Connect addresses: browser SSH from the console
data "aws_ec2_managed_prefix_list" "instance_connect" {
  name = "com.amazonaws.${var.region}.ec2-instance-connect"
}

data "aws_ami" "ubuntu" {
  most_recent = true
  owners      = ["099720109477"] # Canonical
  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd-gp3/ubuntu-noble-24.04-amd64-server-*"]
  }
  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
}

# ------------------------------------------------------------ Security Group
resource "aws_security_group" "app" {
  name        = "meridian-weather-sg"
  description = "Meridian Weather: web, Jenkins, SSH"
  vpc_id      = data.aws_vpc.default.id

  ingress {
    description = "HTTP - application (Traefik ingress)"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }
  ingress {
    description = "Jenkins UI"
    from_port   = 8080
    to_port     = 8080
    protocol    = "tcp"
    cidr_blocks = [var.admin_cidr]
  }
  ingress {
    description = "SonarQube"
    from_port   = 9000
    to_port     = 9000
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }
  ingress {
    description = "Grafana (Kubernetes NodePort)"
    from_port   = 30300
    to_port     = 30300
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }
  ingress {
    description = "Prometheus (Kubernetes NodePort)"
    from_port   = 30900
    to_port     = 30900
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }
  ingress {
    description     = "SSH only via EC2 Instance Connect (AWS console)"
    from_port       = 22
    to_port         = 22
    protocol        = "tcp"
    prefix_list_ids = [data.aws_ec2_managed_prefix_list.instance_connect.id]
  }
  egress {
    description = "All outbound"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = { Name = "meridian-weather-sg" }
}

# ------------------------------------------------------------ IAM (SSM access)
resource "aws_iam_role" "ec2" {
  name        = "meridian-weather-ec2-role"
  description = "Meridian Weather EC2: SSM access + read release artifacts"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "ec2.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy_attachment" "ssm" {
  role       = aws_iam_role.ec2.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

# Release artifacts bucket (S3) - EC2 can read code/release bundles from it
resource "aws_s3_bucket" "artifacts" {
  bucket = "meridian-weather-artifacts-${data.aws_caller_identity.current.account_id}"
}

resource "aws_s3_bucket_public_access_block" "artifacts" {
  bucket                  = aws_s3_bucket.artifacts.id
  block_public_acls       = true
  ignore_public_acls      = true
  block_public_policy     = true
  restrict_public_buckets = true
}

resource "aws_iam_role_policy" "read_artifacts" {
  name = "read-release-artifacts"
  role = aws_iam_role.ec2.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      { Effect = "Allow", Action = ["s3:GetObject"], Resource = "${aws_s3_bucket.artifacts.arn}/releases/*" },
      { Effect = "Allow", Action = ["s3:ListBucket"], Resource = aws_s3_bucket.artifacts.arn }
    ]
  })
}

resource "aws_iam_instance_profile" "ec2" {
  name = "meridian-weather-ec2-profile"
  role = aws_iam_role.ec2.name
}

# ------------------------------------------------------------ Elastic IP
# Allocated first so the public URL can be passed into the bootstrap script.
resource "aws_eip" "app" {
  domain = "vpc"
  tags   = { Name = "meridian-weather-eip" }
}

# ------------------------------------------------------------ EC2 instance
resource "aws_instance" "app" {
  ami                    = data.aws_ami.ubuntu.id
  instance_type          = var.instance_type
  key_name               = var.key_name
  vpc_security_group_ids = [aws_security_group.app.id]
  iam_instance_profile   = aws_iam_instance_profile.ec2.name

  root_block_device {
    volume_size           = var.root_volume_gb
    volume_type           = "gp3"
    encrypted             = true
    delete_on_termination = true
    tags = {
      Name    = "meridian-weather-root"
      Project = "meridian-weather"
    }
  }

  metadata_options {
    http_tokens = "required" # IMDSv2 only
  }

  # Changing user_data on an imported instance would force a replacement
  lifecycle {
    ignore_changes = [user_data, ami]
  }

  user_data = templatefile("${path.module}/user_data.sh.tftpl", {
    repo_url    = var.repo_url
    repo_branch = var.repo_branch
    public_url  = "http://${aws_eip.app.public_ip}"
  })

  tags = { Name = "meridian-weather" }
}

resource "aws_eip_association" "app" {
  instance_id   = aws_instance.app.id
  allocation_id = aws_eip.app.id
}

# ------------------------------------------------------------ Monitoring
resource "aws_sns_topic" "alarms" {
  count = var.alarm_email == "" ? 0 : 1
  name  = "meridian-weather-alarms"
}

resource "aws_sns_topic_subscription" "email" {
  count     = var.alarm_email == "" ? 0 : 1
  topic_arn = aws_sns_topic.alarms[0].arn
  protocol  = "email"
  endpoint  = var.alarm_email
}

resource "aws_cloudwatch_metric_alarm" "cpu_high" {
  alarm_name          = "meridian-weather-cpu-high"
  alarm_description   = "CPU above 80% for 10 minutes"
  namespace           = "AWS/EC2"
  metric_name         = "CPUUtilization"
  statistic           = "Average"
  period              = 300
  evaluation_periods  = 2
  threshold           = 80
  comparison_operator = "GreaterThanThreshold"
  dimensions          = { InstanceId = aws_instance.app.id }
  alarm_actions       = var.alarm_email == "" ? [] : [aws_sns_topic.alarms[0].arn]
}

resource "aws_cloudwatch_metric_alarm" "auto_recover" {
  alarm_name          = "meridian-weather-auto-recover"
  alarm_description   = "Recover the instance onto healthy hardware if the system status check fails"
  namespace           = "AWS/EC2"
  metric_name         = "StatusCheckFailed_System"
  statistic           = "Maximum"
  period              = 60
  evaluation_periods  = 2
  threshold           = 0
  comparison_operator = "GreaterThanThreshold"
  dimensions          = { InstanceId = aws_instance.app.id }
  alarm_actions       = concat(["arn:aws:automate:${var.region}:ec2:recover"], var.alarm_email == "" ? [] : [aws_sns_topic.alarms[0].arn])
}
