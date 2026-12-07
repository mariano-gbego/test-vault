# -----------------------------------------------------------------------------
# Côté AWS (en entreprise : responsabilité de l'équipe cloud)
#
# Crée :
#   - l'utilisateur IAM "vault-root" : l'identité de Vault côté AWS
#   - le rôle IAM "forge-lab-deploy" : ce que la forge a le droit de faire
#
# Volontairement, la CLÉ D'ACCÈS de vault-root n'est PAS créée ici :
# Vault va la faire tourner (rotate-root). Si Terraform la gérait, le prochain
# apply recréerait l'ancienne clé supprimée par Vault. Voir scripts/01.
#
# À lancer avec un profil administrateur : AWS_PROFILE=<admin> terraform apply
# -----------------------------------------------------------------------------

terraform {
  required_version = ">= 1.6"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 5.0, < 7.0"
    }
  }
}

provider "aws" {
  region = var.region
}

variable "region" {
  type    = string
  default = "eu-west-3"
}

variable "vault_user_name" {
  type    = string
  default = "vault-root"
}

variable "forge_role_name" {
  type    = string
  default = "forge-lab-deploy"
}

variable "bucket_prefix" {
  description = "Préfixe des buckets que la forge a le droit de gérer."
  type        = string
  default     = "forge-lab-"
}

data "aws_caller_identity" "current" {}

# --- Identité de Vault --------------------------------------------------------

resource "aws_iam_user" "vault_root" {
  name = var.vault_user_name
  tags = { usage = "vault-aws-secrets-engine" }
}

resource "aws_iam_user_policy" "vault_root" {
  name = "vault-root-minimal"
  user = aws_iam_user.vault_root.name

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        # Nécessaire au rotate-root : Vault gère SA propre clé, et rien d'autre
        Sid    = "SelfKeyRotation"
        Effect = "Allow"
        Action = [
          "iam:GetUser",
          "iam:ListAccessKeys",
          "iam:CreateAccessKey",
          "iam:DeleteAccessKey",
        ]
        Resource = aws_iam_user.vault_root.arn
      },
      {
        # Vault ne peut emprunter QUE les rôles de la forge
        Sid      = "AssumeForgeRoles"
        Effect   = "Allow"
        Action   = "sts:AssumeRole"
        Resource = "arn:aws:iam::${data.aws_caller_identity.current.account_id}:role/forge-*"
      },
    ]
  })
}

# --- Rôle emprunté par la forge -------------------------------------------------

resource "aws_iam_role" "forge_deploy" {
  name                 = var.forge_role_name
  max_session_duration = 7200 # doit être >= au max_sts_ttl du rôle Vault

  # Seul vault-root peut emprunter ce rôle
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { AWS = aws_iam_user.vault_root.arn }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy" "forge_deploy" {
  name = "forge-lab-s3"
  role = aws_iam_role.forge_deploy.id

  # Lab : la forge ne peut gérer que des buckets "forge-lab-*"
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Action = "s3:*"
      Resource = [
        "arn:aws:s3:::${var.bucket_prefix}*",
        "arn:aws:s3:::${var.bucket_prefix}*/*",
      ]
    }]
  })
}

# --- Sorties ------------------------------------------------------------------

output "vault_user_name" {
  value = aws_iam_user.vault_root.name
}

output "forge_role_arn" {
  value = aws_iam_role.forge_deploy.arn
}
