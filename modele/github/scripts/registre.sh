#!/usr/bin/env bash
# Jeton de lecture de l'image privée sur ghcr.io, scellé pour dev et prod (ADR-053, ADR-063 § 4). Lancé par
#   ./init.sh --registre <compte-machine>
# à la racine du dépôt, après le premier run livrer (l'image existe), puis à chaque renouvellement du jeton.
# Demande le jeton classique read:packages du compte machine (sans écho) et sa date d'expiration, puis :
#   - écrit deploy/<app>/dev/registre.sealed.yaml et prod/registre.sealed.yaml (Secret « registre », type
#     dockerconfigjson, scellé en portée strict avec .github/homelab/sealing-<env>.pem, date d'expiration en tête) ;
#   - ajoute registre.sealed.yaml aux resources: des deux kustomization.yaml et imagePullSecrets à base/app.yaml
#     (une seule fois : relancé pour un nouveau jeton, seuls les deux fichiers scellés changent).
# Le jeton ne passe jamais en argument d'une commande ni dans un fichier : printf (interne à bash) dans un tube vers
# base64 puis kubeseal. Aucun accès au cluster : kubeseal --cert chiffre hors ligne.
# Outils : kubeseal (https://github.com/bitnami-labs/sealed-secrets/releases), base64 ; openssl pour l'empreinte.
set -euo pipefail
set +x
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
compte="${1:-}"
jeton="" auth="" json="" dcj=""
trap 'unset jeton auth json dcj' EXIT

echo "[1/4] Vérifications"
[[ "$compte" =~ ^[A-Za-z0-9]([A-Za-z0-9-]{0,37})$ ]] ||
  { echo "usage : ./init.sh --registre <compte-machine> (le compte GitHub qui lit l'image, pas le vôtre)" >&2; exit 2; }
command -v kubeseal >/dev/null || { echo "kubeseal introuvable : installez-le (brew install kubeseal, ou https://github.com/bitnami-labs/sealed-secrets/releases)" >&2; exit 1; }
command -v base64 >/dev/null || { echo "base64 introuvable" >&2; exit 1; }
# Motif mon[p]rojet, jamais le mot entier : init.sh le remplacerait aussi dans ce fichier.
! grep -rqwE "mon[p]rojet" deploy 2>/dev/null || { echo "modèle pas encore personnalisé : lancez d'abord ./init.sh <projet>" >&2; exit 1; }
apps=(); for d in deploy/*/; do [ -f "${d}base/app.yaml" ] && apps+=("${d%/}"); done
[ "${#apps[@]}" = 1 ] || { echo "une seule app attendue dans deploy/ (trouvé : ${apps[*]:-aucune})" >&2; exit 1; }
D="${apps[0]}"
for env in dev prod; do
  cert=".github/homelab/sealing-$env.pem"
  [ -f "$cert" ] || { echo "$cert absent : mettez à jour la chaîne de livraison (avertissement « Chaîne de livraison à mettre à jour »)" >&2; exit 1; }
  [ -f "$D/$env/kustomization.yaml" ] || { echo "$D/$env/kustomization.yaml absent" >&2; exit 1; }
  if command -v openssl >/dev/null; then
    echo "certificat $env : $(openssl x509 -noout -fingerprint -sha256 -in "$cert" | sed 's/.*=//')"
  fi
done
ns="$(sed -nE 's/^namespace: *([a-z0-9-]+).*/\1/p' "$D/dev/kustomization.yaml")"
[ -n "$ns" ] && [ "$ns" = "$(sed -nE 's/^namespace: *([a-z0-9-]+).*/\1/p' "$D/prod/kustomization.yaml")" ] ||
  { echo "namespace introuvable ou différent entre $D/dev et $D/prod" >&2; exit 1; }
grep -q imagePullSecrets "$D/base/app.yaml" || [ "$(grep -c '^      containers:$' "$D/base/app.yaml")" = 1 ] ||
  { echo "$D/base/app.yaml : bloc « containers: » du pod introuvable, ajoutez imagePullSecrets à la main (guide, image privée)" >&2; exit 1; }

echo "[2/4] Jeton du compte machine $compte"
printf 'Jeton classique read:packages de %s (rien ne s'\''affiche), puis Entrée : ' "$compte" >&2
IFS= read -rs jeton || true; echo >&2
[[ "$jeton" =~ ^ghp_[A-Za-z0-9]{36}$ ]] ||
  { echo "jeton refusé : un jeton classique commence par ghp_ (les jetons fine-grained ne lisent pas ghcr.io)" >&2; exit 1; }
printf "Date d'expiration du jeton (AAAA-MM-JJ) : " >&2
IFS= read -r expire || true
[[ "$expire" =~ ^20[0-9]{2}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])$ ]] ||
  { echo "date refusée : « $expire », attendu AAAA-MM-JJ (celle affichée par GitHub à la création du jeton)" >&2; exit 1; }
[[ "$expire" > "$(date +%F)" ]] || { echo "date refusée : $expire est passée, le jeton a expiré" >&2; exit 1; }

echo "[3/4] Scellement (portée strict, namespace $ns, Secret registre)"
auth="$(printf '%s:%s' "$compte" "$jeton" | base64 | tr -d '\n')"
json="$(printf '{"auths":{"ghcr.io":{"username":"%s","password":"%s","auth":"%s"}}}' "$compte" "$jeton" "$auth")"
dcj="$(printf '%s' "$json" | base64 | tr -d '\n')"
unset jeton auth json
# Les deux environnements sont scellés avant toute écriture : un échec ne laisse jamais un seul des deux fichiers.
scelle_dev="" scelle_prod=""
for env in dev prod; do
  if ! scelle="$(printf 'apiVersion: v1\nkind: Secret\nmetadata:\n  name: registre\n  namespace: %s\ntype: kubernetes.io/dockerconfigjson\ndata:\n  .dockerconfigjson: %s\n' "$ns" "$dcj" |
    kubeseal --cert ".github/homelab/sealing-$env.pem" --scope strict --format yaml)" ||
    [[ "$scelle" != *"kind: SealedSecret"* ]]; then
    echo "kubeseal a échoué pour $env : rien n'est écrit" >&2; exit 1
  fi
  if [ "$env" = dev ]; then scelle_dev="$scelle"; else scelle_prod="$scelle"; fi
done
for env in dev prod; do
  f="$D/$env/registre.sealed.yaml"; scelle="$scelle_dev"; [ "$env" = dev ] || scelle="$scelle_prod"
  { printf '# Jeton de lecture de ghcr.io du compte machine %s, scellé pour %s par ./init.sh --registre.\n' "$compte" "$env"
    printf '# Expire le %s : avant cette date, nouveau jeton puis ./init.sh --registre %s (sinon ImagePullBackOff).\n' "$expire" "$compte"
    printf '%s\n' "$scelle"; } >"$f"
  echo "écrit : $f"
done
unset dcj

echo "[4/4] Déclaration"
for env in dev prod; do
  k="$D/$env/kustomization.yaml"
  if grep -qE '^  - registre\.sealed\.yaml *$' "$k"; then echo "$k : déjà déclaré"
  else perl -0pi -e 's/^resources:\n/resources:\n  - registre.sealed.yaml\n/m' "$k"; echo "$k : registre.sealed.yaml ajouté aux resources"; fi
done
if grep -q imagePullSecrets "$D/base/app.yaml"; then echo "$D/base/app.yaml : imagePullSecrets déjà présent"
else
  perl -pi -e 's/^      containers:$/      imagePullSecrets:\n        - name: registre      # jeton de lecture de l'\''image (registre.sealed.yaml)\n      containers:/' "$D/base/app.yaml"
  echo "$D/base/app.yaml : imagePullSecrets registre ajouté"
fi
echo "Fait. Relisez git diff (aucun jeton en clair), puis une branche et une PR. Rappel : le jeton expire le $expire."
