# -----------------------------------------------------------------------------
# Morceau 2 — équivalent secure-app (type = "aws_role", cible provisioning)
# Déclare les rôles que la forge peut demander, et produit la policy Vault
# qui l'y autorise. Uniquement des identifiants STS (assumed_role).
# -----------------------------------------------------------------------------

terraform {
  required_providers {
    vault = {
      source  = "hashicorp/vault"
      version = ">= 4.0, < 6.0"
    }
  }
}

variable "backend" {
  description = "Chemin du moteur AWS (sortie path du module aws-secrets-engine)."
  type        = string
}

variable "roles" {
  description = "Rôles Vault à créer : nom => ARN(s) du rôle IAM à emprunter et durées de vie (secondes)."
  type = map(object({
    role_arns       = list(string)
    default_sts_ttl = optional(number, 3600)
    max_sts_ttl     = optional(number, 7200)
  }))

  validation {
    condition = alltrue(flatten([
      for r in values(var.roles) : [
        for a in r.role_arns : can(regex("^arn:aws:iam::[0-9]{12}:role/.+$", a))
      ]
    ]))
    error_message = "Chaque role_arns doit contenir des ARN de rôle IAM valides (arn:aws:iam::<compte>:role/<nom>)."
  }

  validation {
    condition = alltrue([
      for r in values(var.roles) :
      r.default_sts_ttl >= 900 && r.default_sts_ttl <= r.max_sts_ttl && r.max_sts_ttl <= 7200
    ])
    error_message = "Il faut 900 <= default_sts_ttl <= max_sts_ttl <= 7200 secondes."
  }
}

resource "vault_aws_secret_backend_role" "this" {
  for_each = var.roles

  backend         = var.backend
  name            = each.key
  credential_type = "assumed_role" # jamais de clés IAM longue durée
  role_arns       = each.value.role_arns
  default_sts_ttl = each.value.default_sts_ttl
  max_sts_ttl     = each.value.max_sts_ttl
}

# Policy à attacher à l'identité de la forge (rôle "iac" en entreprise)
output "policy_hcl" {
  value = join("\n", [
    for name in keys(var.roles) : <<-EOT
      # AWS STS - ${name}
      path "${var.backend}/sts/${name}" {
        capabilities = ["update"]
      }
      path "${var.backend}/creds/${name}" {
        capabilities = ["read"]
      }
    EOT
  ])
}

output "roles" {
  value = { for name, r in vault_aws_secret_backend_role.this : name => "${var.backend}/sts/${name}" }
}
