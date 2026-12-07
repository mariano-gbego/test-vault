# -----------------------------------------------------------------------------
# Morceau 3 — l'étape de pipeline de la forge.
# À SOURCER (pas à exécuter) pour que les variables restent dans le shell :
#
#   source scripts/03-forge-get-creds.sh [mount] [rôle] [ttl]
#
# Dans un pod (Tekton / OpenShift) : se connecte à Vault avec le ServiceAccount.
#   Variables attendues : VAULT_ADDR, VAULT_K8S_MOUNT, VAULT_K8S_ROLE (défaut iac)
# En local : utilise le VAULT_TOKEN déjà exporté (token "forge" du README).
# -----------------------------------------------------------------------------

_mount="${1:-forge/aws}"
_role="${2:-deploy-lab}"
_ttl="${3:-1h}"

if [ -n "${KUBERNETES_SERVICE_HOST:-}" ]; then
  VAULT_TOKEN=$(vault write -field=token "auth/${VAULT_K8S_MOUNT:?VAULT_K8S_MOUNT manquant}/login" \
    role="${VAULT_K8S_ROLE:-iac}" \
    jwt=@/var/run/secrets/kubernetes.io/serviceaccount/token) || return 1
  export VAULT_TOKEN
fi

_creds=$(vault write -format=json "$_mount/sts/$_role" ttl="$_ttl") || return 1

export AWS_ACCESS_KEY_ID=$(echo "$_creds" | jq -r .data.access_key)
export AWS_SECRET_ACCESS_KEY=$(echo "$_creds" | jq -r .data.secret_key)
export AWS_SESSION_TOKEN=$(echo "$_creds" | jq -r .data.security_token)
_lease=$(echo "$_creds" | jq -r .lease_duration)

# Les variables d'environnement priment sur le profil, mais on évite toute ambiguïté
unset AWS_PROFILE _creds

echo "Identifiants STS chargés pour $_mount/sts/$_role (valables ${_lease}s)."
unset _mount _role _ttl _lease
