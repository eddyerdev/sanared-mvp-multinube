terraform {
  backend "s3" {
    bucket       = "g4-sanared-tfstate-654654589924"
    key          = "azure/terraform.tfstate"
    region       = "us-east-1"
    encrypt      = true
    use_lockfile = true
  }
}