variable "region" {
  description = "AWS region"
  type        = string
  default     = "us-east-1"
}

variable "instance_type" {
  description = "EC2 size. m7i-flex.large (2 vCPU / 8 GB) is free-tier eligible on new AWS accounts"
  type        = string
  default     = "m7i-flex.large"
}

variable "root_volume_gb" {
  description = "Root EBS volume size (GB). 50 GB fits Jenkins, SonarQube, Prometheus, k3s and the image registry"
  type        = number
  default     = 50
}

variable "key_name" {
  description = "Existing EC2 key pair for SSH access"
  type        = string
  default     = "rizwan-key"
}

variable "admin_cidr" {
  description = "CIDR allowed to reach Jenkins (8080). Set to your own IP, e.g. 203.0.113.10/32"
  type        = string
  default     = "0.0.0.0/0"
}

variable "repo_url" {
  description = "Git repository that EC2 clones and Jenkins builds"
  type        = string
  default     = "https://github.com/rizwankhan1144/meridian-weather.git"
}

variable "repo_branch" {
  description = "Branch to deploy"
  type        = string
  default     = "devops"
}

variable "alarm_email" {
  description = "Optional e-mail for CloudWatch alarm notifications (empty = no SNS topic)"
  type        = string
  default     = ""
}
