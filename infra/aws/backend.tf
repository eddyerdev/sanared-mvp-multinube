terraform {
  backend "s3" {
    bucket       = "g4-sanared-tfstate-654654589924"
    key          = "aws/terraform.tfstate"
    region       = "us-east-1"
    encrypt      = true
    use_lockfile = true # bloqueo para que dos personas no apliquen a la vez
  }
}