output "instance_id" {
  value = aws_instance.app.id
}

output "public_ip" {
  value = aws_eip.app.public_ip
}

output "app_url" {
  value = "http://${aws_eip.app.public_ip}"
}

output "jenkins_url" {
  value = "http://${aws_eip.app.public_ip}:8080"
}

output "ssh_command" {
  value = "ssh -i ${var.key_name}.pem ubuntu@${aws_eip.app.public_ip}"
}

output "jenkins_password_command" {
  description = "Run on the server to read the Jenkins admin password"
  value       = "sudo grep JENKINS_ADMIN_PASSWORD /opt/meridian/secrets/jenkins.env"
}
