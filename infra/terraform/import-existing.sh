#!/usr/bin/env bash
# Bring the resources that were created for this project (Dec 2026) under
# Terraform state, so "terraform plan" manages them instead of duplicating them.
# Run once, from this folder, after "terraform init".
set -e
terraform import aws_security_group.app                 sg-0294fdca46834be1c
terraform import aws_iam_role.ec2                       meridian-weather-ec2-role
terraform import aws_iam_role_policy_attachment.ssm     meridian-weather-ec2-role/arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore
terraform import aws_iam_role_policy.read_artifacts     meridian-weather-ec2-role:read-release-artifacts
terraform import aws_iam_instance_profile.ec2           meridian-weather-ec2-profile
terraform import aws_s3_bucket.artifacts                meridian-weather-artifacts-306180879040
terraform import aws_s3_bucket_public_access_block.artifacts meridian-weather-artifacts-306180879040
terraform import aws_eip.app                            eipalloc-0552c4c3e656b6233
terraform import aws_instance.app                       i-0121bcc963ea5f980
terraform import aws_eip_association.app                eipassoc-07eae073379ba553d
terraform import aws_cloudwatch_metric_alarm.cpu_high   meridian-weather-cpu-high
terraform import aws_cloudwatch_metric_alarm.auto_recover meridian-weather-auto-recover
terraform plan
