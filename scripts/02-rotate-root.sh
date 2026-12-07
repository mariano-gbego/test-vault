#!/usr/bin/env bash
# -----------------------------------------------------------------------------
# Première rotation (et suivantes) de la clé de Vault côté AWS.
#
# Ce que fait Vault pendant rotate-root :
#   1. iam:GetUser          -> retrouve l'utilisateur derrière la clé actuelle
#   2. iam:CreateAccessKey  -> crée une nouvelle clé (K2)
#   3. enregistre K2 dans sa configuration
#   4. iam:DeleteAccessKey  -> supprime l'ancienne clé (K1)
# Après ça, plus personne ne connaît la clé : K1 n'existe plus, K2 n'est
# jamais renvoyée par Vault.
#
# Prérequis : VAULT_ADDR + VAULT_TOKEN (root), profil AWS admin pour la vérif.
# -----------------------------------------------------------------------------
set -euo pipefail

MOUNT="${1:-forge/aws}"
USER_NAME="${2:-vault-root}"
ENV_FILE="$(cd "$(dirname "$0")/.." && pwd)/.vault-root-key.env"

echo "== Avant rotation : clés de $USER_NAME côté AWS"
aws iam list-access-keys --user-name "$USER_NAME" \
  --query 'AccessKeyMetadata[].[AccessKeyId,Status,CreateDate]' --output table

echo "== Rotation"
vault write -f "$MOUNT/config/rotate-root" >/dev/null

# IAM est cohérent "à terme" : la nouvelle clé peut mettre quelques secondes
# à être utilisable, et l'ancienne à disparaître de la liste.
sleep 10

echo "== Après rotation : clés de $USER_NAME côté AWS"
aws iam list-access-keys --user-name "$USER_NAME" \
  --query 'AccessKeyMetadata[].[AccessKeyId,Status,CreateDate]' --output table

echo "== Clé connue de Vault (access key seulement, le secret n'est jamais renvoyé)"
vault read -field=access_key "$MOUNT/config/root"
echo

if [ -f "$ENV_FILE" ]; then
  rm -f "$ENV_FILE"
  echo "== $ENV_FILE supprimé : la clé initiale n'existe plus côté AWS."
fi

echo
echo "Vérifie : une seule clé côté AWS, avec un ID différent d'avant,"
echo "et identique à celle affichée par Vault."
