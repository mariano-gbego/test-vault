# Lab — Forge → AWS via Vault (jetons STS)

Objectif : la forge crée des ressources AWS avec des identifiants **temporaires**
délivrés par Vault, sans aucune clé AWS fixe dans la pipeline ni dans le state.

```
pipeline forge ──token Vault──▶ Vault ──sts:AssumeRole (clé vault-root)──▶ AWS
pipeline ◀── accès temporaire (1 h) ─┘
pipeline ──▶ terraform apply ──▶ bucket S3 créé
```

## Contenu

| Dossier | Rôle | En entreprise |
| --- | --- | --- |
| `aws-bootstrap/` | Utilisateur IAM `vault-root` + rôle IAM `forge-lab-deploy` | Équipe cloud |
| `modules/aws-secrets-engine/` | Morceau 1 : monter le moteur AWS dans Vault | `init-secure-app` |
| `modules/aws-secret-roles/` | Morceau 2 : déclarer les rôles + la policy de la forge | `secure-app` (`type = "aws_role"`) |
| `lab/` | Assemble les morceaux 1 et 2 | Appel des modules |
| `scripts/03-forge-get-creds.sh` | Morceau 3 : l'étape de pipeline | Tâche Tekton |
| `sample-project/` | Un projet de la forge qui crée un bucket | Projet applicatif |

## Prérequis

- `vault`, `terraform` (>= 1.6), `aws` CLI v2, `jq`
- Un profil AWS **administrateur** (pour `aws-bootstrap` et les scripts 01/02)
- Bash (Linux, macOS ou WSL)

## Étape 0 — Vault local

Dans un terminal dédié (il reste ouvert) :

```bash
vault server -dev -dev-root-token-id=root
```

> ⚠️ Le mode dev garde tout **en mémoire**. Si tu l'arrêtes après le rotate-root,
> la clé de `vault-root` connue de Vault est perdue. Voir « Reprise après redémarrage ».

Dans le terminal de travail :

```bash
export VAULT_ADDR=http://127.0.0.1:8200
export VAULT_TOKEN=root
export AWS_PROFILE=<ton-profil-admin>
```

## Étape 1 — Côté AWS : identité de Vault et rôle de la forge

```bash
cd aws-bootstrap
terraform init
terraform apply
cd ..
```

Crée :
- `vault-root` : peut gérer **sa propre** clé et emprunter les rôles `forge-*`, rien d'autre ;
- `forge-lab-deploy` : empruntable **uniquement** par `vault-root`, durée de session max 2 h,
  droits limités aux buckets `forge-lab-*`.

La clé d'accès de `vault-root` n'est **pas** créée par Terraform : si elle l'était,
le prochain `apply` recréerait la clé que Vault a supprimée en la faisant tourner.

## Étape 2 — Créer la clé initiale (root access key / root secret key)

```bash
./scripts/01-create-root-key.sh
```

Le script :
1. vérifie que `vault-root` n'a **aucune** clé (IAM en autorise 2 par utilisateur,
   et la rotation a besoin d'une place libre) ;
2. crée la clé avec `aws iam create-access-key` ;
3. l'écrit dans `.vault-root-key.env` (droits 600, jamais affichée), sous forme de
   variables `TF_VAR_vault_iam_access_key` / `TF_VAR_vault_iam_secret_key`.

Équivalent manuel, si tu préfères :
```bash
aws iam create-access-key --user-name vault-root
# puis exporter AccessKeyId et SecretAccessKey dans TF_VAR_vault_iam_access_key / _secret_key
```

## Étape 3 — Configurer Vault (morceaux 1 et 2)

```bash
source .vault-root-key.env
export TF_VAR_forge_role_arn=$(terraform -chdir=aws-bootstrap output -raw forge_role_arn)

cd lab
terraform init
terraform apply
cd ..
```

Crée dans Vault :
- le moteur `forge/aws`, configuré avec la clé initiale ;
- le rôle `forge/aws/roles/deploy-lab` (`assumed_role` → `forge-lab-deploy`, 1 h par défaut, 2 h max) ;
- la policy `forge-iac` : droit de demander `forge/aws/sts/deploy-lab`, et rien d'autre.

## Étape 4 — Première rotation

```bash
./scripts/02-rotate-root.sh
```

Ce qui se passe :

| Avant | Pendant `rotate-root` | Après |
| --- | --- | --- |
| Clé K1 créée par toi, connue de toi, de Vault et du state Terraform | Vault crée K2, l'enregistre, puis supprime K1 | Seul Vault connaît K2 ; K1 n'existe plus nulle part |

À vérifier dans la sortie du script :
- côté AWS, **une seule** clé, avec un ID **différent** d'avant ;
- cet ID est le même que celui affiché par `vault read forge/aws/config/root` ;
- `.vault-root-key.env` est supprimé (la clé qu'il contenait est morte).

Pourquoi le `ignore_changes = [access_key, secret_key]` du module 1 est vital : sans
lui, le prochain `terraform apply` dans `lab/` renverrait K1 (supprimée) à Vault, et
le moteur ne marcherait plus. Vérifie-le :

```bash
cd lab && terraform plan && cd ..   # doit afficher : No changes
```

**Rotations suivantes** : relancer simplement `02-rotate-root.sh`. Vault Community n'a
pas de rotation automatique de la clé racine : en entreprise, prévoir un job planifié
(pipeline ou cron) qui lance `vault write <mount>/config/rotate-root`.

## Étape 5 — Jouer la forge (morceau 3)

Ouvre un **nouveau terminal** (pour ne pas mélanger avec le token root) :

```bash
export VAULT_ADDR=http://127.0.0.1:8200
# Token qui simule la pipeline : il n'a que la policy forge-iac
export VAULT_TOKEN=$(VAULT_TOKEN=root vault token create -policy=forge-iac -ttl=2h -field=token)

source scripts/03-forge-get-creds.sh forge/aws deploy-lab 1h
aws sts get-caller-identity
```

Attendu : `arn:aws:sts::<compte>:assumed-role/forge-lab-deploy/vault-...`
→ la forge agit **sous le rôle**, avec des identifiants qui expirent.

Puis le projet :

```bash
cd sample-project
terraform init
terraform apply     # crée forge-lab-xxxxxxxx
terraform destroy
cd ..
```

## Étape 6 — Tests négatifs (le plus intéressant)

Toujours dans le terminal « forge » :

| Test | Commande | Attendu |
| --- | --- | --- |
| Bucket hors périmètre | `aws s3 mb s3://autre-nom-$RANDOM` | `AccessDenied` |
| Lire la config du moteur | `vault read forge/aws/config/root` | `permission denied` |
| Durée trop longue | `vault write forge/aws/sts/deploy-lab ttl=5h` | Refus ou plafonnement à 2 h |
| Expiration | ttl `15m`, attendre, puis `aws sts get-caller-identity` | `ExpiredToken` |
| Révocation | `VAULT_TOKEN=root vault lease revoke -prefix forge/aws/sts/` | Pour STS, sans effet : un jeton STS ne se révoque pas, il expire. D'où l'intérêt de durées courtes |

## Reprise après redémarrage de Vault dev

Vault dev a tout oublié, et la clé K2 qu'il détenait n'est connue de personne :
1. supprimer K2 côté AWS : `aws iam list-access-keys --user-name vault-root` puis
   `aws iam delete-access-key --user-name vault-root --access-key-id <ID>` ;
2. supprimer le state du lab : `rm lab/terraform.tfstate*` ;
3. reprendre à l'étape 2.

C'est aussi la procédure de « bris de glace » en entreprise si la clé de Vault est perdue
ou compromise : un administrateur IAM supprime la clé, en recrée une, et on relance la
configuration + `rotate-root`.

## Nettoyage

```bash
# terminal admin (VAULT_TOKEN=root, AWS_PROFILE admin)
cd sample-project && terraform destroy; cd ..    # si pas déjà fait
cd lab && terraform destroy; cd ..
# la clé détenue par Vault doit être supprimée à la main, sinon le destroy IAM échoue
aws iam list-access-keys --user-name vault-root
aws iam delete-access-key --user-name vault-root --access-key-id <ID>
cd aws-bootstrap && terraform destroy; cd ..
```

## Ce que le lab ne couvre pas (différences avec l'entreprise)

- **Namespaces** : Vault dev est Community, sans namespace. En entreprise, le moteur
  vit dans le namespace de l'application (`<app_id>/aws`).
- **Auth de la forge** : ici un token avec la policy `forge-iac`. En entreprise, le pod
  Tekton se connecte en auth Kubernetes (rôle `iac`) : le script 03 le gère déjà si
  `KUBERNETES_SERVICE_HOST`, `VAULT_K8S_MOUNT` et `VAULT_K8S_ROLE` sont définis.
- **State Terraform du lab** : la clé initiale y est stockée (marquée sensible). Elle est
  inoffensive après le rotate-root, mais en entreprise le state doit rester protégé.
