#!/usr/bin/env bash
# -----------------------------------------------------------------------------
# Crée la clé d'accès INITIALE de l'utilisateur IAM de Vault.
# À lancer avec un profil administrateur AWS.
#
# Cette clé ne vit que quelques minutes : elle sert à configurer le moteur,
# puis Vault la remplace au premier rotate-root (scripts/02).
# -----------------------------------------------------------------------------
set -euo pipefail

USER_NAME="${1:-vault-root}"
OUT="$(cd "$(dirname "$0")/.." && pwd)/.vault-root-key.env"

command -v aws >/dev/null || { echo "aws CLI introuvable"; exit 1; }
command -v jq  >/dev/null || { echo "jq introuvable"; exit 1; }

# IAM limite à 2 clés par utilisateur, et rotate-root a besoin d'une place libre :
# on exige donc ZÉRO clé existante avant de créer la clé initiale.
count=$(aws iam list-access-keys --user-name "$USER_NAME" \
  --query 'length(AccessKeyMetadata)' --output text)
if [ "$count" -ne 0 ]; then
  echo "Erreur : $USER_NAME a déjà $count clé(s)."
  echo "Supprime-les d'abord : aws iam list-access-keys --user-name $USER_NAME"
  exit 1
fi

key=$(aws iam create-access-key --user-name "$USER_NAME" --output json)
key_id=$(echo "$key" | jq -r .AccessKey.AccessKeyId)

umask 077
{
  echo "export TF_VAR_vault_iam_access_key=$key_id"
  echo "export TF_VAR_vault_iam_secret_key=$(echo "$key" | jq -r .AccessKey.SecretAccessKey)"
} > "$OUT"
unset key

echo "Clé initiale créée pour $USER_NAME : $key_id"
echo "Écrite dans $OUT (droits 600, jamais affichée)."
echo "Elle sera supprimée par scripts/02-rotate-root.sh."
