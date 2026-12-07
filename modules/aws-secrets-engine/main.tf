# -----------------------------------------------------------------------------
# Morceau 1 — équivalent init-secure-app
# Monte le moteur de secrets AWS et lui donne l'identité de Vault côté AWS.
# Le provider est reçu de l'appelant (providers externalisés).
# -----------------------------------------------------------------------------

terraform {
  required_providers {
    vault = {
      source  = "hashicorp/vault"
      version = ">= 4.0, < 6.0"
    }
  }
}

variable "path" {
  description = "Chemin de montage du moteur (ex. forge/aws)."
  type        = string
}

variable "region" {
  type    = string
  default = "eu-west-3"
}

variable "access_key" {
  description = "Access key initiale de l'utilisateur IAM de Vault. Remplacée par Vault au premier rotate-root."
  type        = string
  sensitive   = true
}

variable "secret_key" {
  description = "Secret key initiale de l'utilisateur IAM de Vault. Remplacée par Vault au premier rotate-root."
  type        = string
  sensitive   = true
}

variable "default_lease_ttl_seconds" {
  type    = number
  default = 3600
}

variable "max_lease_ttl_seconds" {
  type    = number
  default = 7200
}

resource "vault_aws_secret_backend" "this" {
  path                      = var.path
  description               = "Moteur de secrets AWS (STS) - gere par Terraform"
  region                    = var.region
  access_key                = var.access_key
  secret_key                = var.secret_key
  default_lease_ttl_seconds = var.default_lease_ttl_seconds
  max_lease_ttl_seconds     = var.max_lease_ttl_seconds

  lifecycle {
    # Après rotate-root, Vault détient une nouvelle clé que Terraform ne connaît pas.
    # Sans ceci, le prochain apply réécrirait l'ancienne clé (supprimée côté AWS)
    # et casserait le moteur.
    ignore_changes = [access_key, secret_key]
  }
}

output "path" {
  value = vault_aws_secret_backend.this.path
}
