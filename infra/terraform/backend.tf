# Terraform state is stored in S3 so it is shared and survives laptop changes.
# On a brand-new AWS account the bucket does not exist yet: comment this block
# out for the first "terraform apply", then uncomment and run
# "terraform init -migrate-state".
terraform {
  backend "s3" {
    bucket       = "meridian-weather-artifacts-306180879040"
    key          = "terraform/meridian-weather.tfstate"
    region       = "us-east-1"
    encrypt      = true
    use_lockfile = true # S3-native state locking (Terraform >= 1.10)
  }
}
