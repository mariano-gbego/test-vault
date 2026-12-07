# -----------------------------------------------------------------------------
# Morceau 3 — un projet de la forge
# Aucune clé ici : le provider aws lit AWS_ACCESS_KEY_ID / AWS_SECRET_ACCESS_KEY /
# AWS_SESSION_TOKEN chargés par scripts/03-forge-get-creds.sh.
# Rien n'est donc écrit dans le state.
# -----------------------------------------------------------------------------

terraform {
  required_version = ">= 1.6"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 5.0, < 7.0"
    }
    random = {
      source  = "hashicorp/random"
      version = ">= 3.0, < 4.0"
    }
  }
}

provider "aws" {
  region = "eu-west-3"
}

data "aws_caller_identity" "current" {}

resource "random_id" "suffix" {
  byte_length = 4
}

# Autorisé : le nom commence par forge-lab-
resource "aws_s3_bucket" "test" {
  bucket        = "forge-lab-${random_id.suffix.hex}"
  force_destroy = true
}

output "bucket" {
  value = aws_s3_bucket.test.bucket
}

output "identite_utilisee" {
  description = "Doit afficher assumed-role/forge-lab-deploy/vault-..."
  value       = data.aws_caller_identity.current.arn
}
