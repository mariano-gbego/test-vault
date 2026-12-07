# -----------------------------------------------------------------------------
# Assemblage du lab : ce que feraient init-secure-app + secure-app pour la forge
#
# Prérequis :
#   export VAULT_ADDR=http://127.0.0.1:8200
#   export VAULT_TOKEN=root
#   source ../.vault-root-key.env        # créé par scripts/01-create-root-key.sh
#   export TF_VAR_forge_role_arn=$(terraform -chdir=../aws-bootstrap output -raw forge_role_arn)
# -----------------------------------------------------------------------------

terraform {
  required_version = ">= 1.6"
  required_providers {
    vault = {
      source  = "hashicorp/vault"
      version = ">= 4.0, < 6.0"
    }
  }
}

# Adresse et token lus dans VAULT_ADDR / VAULT_TOKEN
provider "vault" {}

variable "app_id" {
  type    = string
  default = "forge"
}

variable "region" {
  type    = string
  default = "eu-west-3"
}

variable "vault_iam_access_key" {
  type      = string
  sensitive = true
}

variable "vault_iam_secret_key" {
  type      = string
  sensitive = true
}

variable "forge_role_arn" {
  type = string
}

# Morceau 1 : activer le moteur
module "aws_engine" {
  source = "../modules/aws-secrets-engine"

  path       = "${var.app_id}/aws"
  region     = var.region
  access_key = var.vault_iam_access_key
  secret_key = var.vault_iam_secret_key
}

# Morceau 2 : déclarer les rôles de la forge
module "aws_roles" {
  source = "../modules/aws-secret-roles"

  backend = module.aws_engine.path
  roles = {
    "deploy-lab" = {
      role_arns       = [var.forge_role_arn]
      default_sts_ttl = 3600
      max_sts_ttl     = 7200
    }
  }
}

# Policy de la forge (rôle "iac" en entreprise)
resource "vault_policy" "forge_iac" {
  name   = "${var.app_id}-iac"
  policy = module.aws_roles.policy_hcl
}

output "engine_path" {
  value = module.aws_engine.path
}

output "forge_policy" {
  value = vault_policy.forge_iac.name
}

output "roles" {
  value = module.aws_roles.roles
}
