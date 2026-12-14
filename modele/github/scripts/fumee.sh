#!/usr/bin/env bash
# Test de fumée après déploiement : pour chaque app et environnement touchés entre deux commits de main (ou tous avec
# « tout »), attend que /health réponde « ok <tag> » (https://<app>.alson-dev.fr en dev, https://<app>.alson-lab.fr en
# prod), le tag de deploy/<app>/<env>/kustomization.yaml, pendant FUMEE_DELAI secondes au plus (360). Un changement de
# base/ vaut pour les deux environnements.
#   - réponse attendue : réussite ;
#   - redirection vers Access : chemin non ouvert (app protégée par Access en prod ; anormal en dev),
#     test sauté sans échec, avec une notice ;
#   - environnement qui sert encore la page d'exemple du modèle (image EXEMPLE, sans /health) : retiré des couples à
#     vérifier, avec une notice ; le test commence à la première livraison. « app <app> <env> » ne trie pas ;
#   - autre réponse jusqu'au délai (ancienne version, 404, 502) : échec, avec la dernière réponse.
# Usage : fumee.sh <commit avant> <commit après> | fumee.sh tout | fumee.sh app <app> <env> (livrer.yml)
# FUMEE_URL (tests) : modèle d'URL où %a = app, %e = env ; FUMEE_PAS : secondes entre deux essais (15).
set -uo pipefail
DELAI="${FUMEE_DELAI:-360}" PAS="${FUMEE_PAS:-15}"
# --lister (tests) : affiche les couples « app env » retenus, sans rien interroger.
lister=0; args=()
for a in "$@"; do if [ "$a" = --lister ]; then lister=1; else args+=("$a"); fi; done
set -- "${args[@]}"

url() { # url <app> <env>
  if [ -n "${FUMEE_URL:-}" ]; then local u="${FUMEE_URL//%a/$1}"; echo "${u//%e/$2}"
  elif [ "$2" = dev ]; then echo "https://$1.alson-dev.fr/health"
  else echo "https://$1.alson-lab.fr/health"; fi
}
tag() { sed -nE 's/^ +newTag: *([^ #]+).*/\1/p' "deploy/$1/$2/kustomization.yaml" 2>/dev/null | head -1; }
# Image de la page d'exemple du modèle (deploy/hello) : elle n'a pas de /health, il n'y a donc rien à lui demander.
EXEMPLE="ghcr.io/nginx/nginx-unprivileged"
nom() { sed -nE 's/^ +newName: *([^ #]+).*/\1/p' "deploy/$1/$2/kustomization.yaml" 2>/dev/null | head -1; }
sans_exemple() { # filtre de couples « app env » : retire ceux qui servent la page d'exemple, notice sur stderr
  local a e
  while read -r a e; do
    [ -n "${a:-}" ] && [ -n "${e:-}" ] || continue
    if [ "$(nom "$a" "$e")" = "$EXEMPLE" ]; then
      echo "::notice title=Page d'exemple, pas de test de fumée ($a/$e)::deploy/$a/$e sert encore la page d'exemple du modèle, qui n'a pas de /health : rien à vérifier. Le test commence à votre première livraison." >&2
    else echo "$a $e"; fi
  done
}

# Couples « app env » à vérifier.
if [ "${1:-}" = app ]; then
  cibles="$2 $3"
elif [ "${1:-}" = tout ]; then
  cibles="$(for d in deploy/*/; do a="$(basename "$d")"; for e in dev prod; do [ -d "deploy/$a/$e" ] && echo "$a $e"; done; done | sans_exemple)"
else
  avant="$1" apres="$2"
  if [ -z "$avant" ] || [[ "$avant" =~ ^0+$ ]] || ! git cat-file -e "$avant^{commit}" 2>/dev/null; then
    cibles="$("$0" tout --lister)"
  else
    cibles="$(git diff --name-only "$avant" "$apres" -- deploy/ | awk -F/ 'NF >= 4 {
      if ($3 == "base") { print $2 " dev"; print $2 " prod" } else if ($3 == "dev" || $3 == "prod") print $2 " " $3 }' |
      sort -u | while read -r a e; do [ -d "deploy/$a/$e" ] && echo "$a $e"; done | sans_exemple)"
  fi
fi
[ "$lister" = 1 ] && { echo "$cibles"; exit 0; }
[ -n "$cibles" ] || { echo "Aucun environnement déployé touché : rien à vérifier."; exit 0; }

echecs=0
corpsf="$(mktemp)"; trap 'rm -f "$corpsf"' EXIT
while read -r app env; do
  attendu="ok $(tag "$app" "$env")" u="$(url "$app" "$env")" fin=$((SECONDS + DELAI)) dernier=""
  echo "== $app/$env : $u, attendu « $attendu »"
  while :; do
    r="$(curl -s --max-time 10 -o "$corpsf" -w '%{http_code} %{redirect_url}' "$u" 2>/dev/null || echo "000 ")"
    corps="$(head -c 200 "$corpsf" 2>/dev/null | tr -d '\r' | head -1)"
    case "$r" in
      30[12378]\ *cloudflareaccess.com*)
        echo "::notice title=Test de fumée sauté ($app/$env)::$u demande une connexion Access : chemin de santé non ouvert (app protégée par Access ; en dev, prévenez l'admin). Rien à vérifier."
        continue 2 ;;
      200\ *) [ "$corps" = "$attendu" ] && { echo "OK $app/$env : « $corps »"; continue 2; } ;;
    esac
    dernier="${r%% *} « $corps »"
    [ "$SECONDS" -lt "$fin" ] || break
    sleep "$PAS"
  done
  echo "::error title=Test de fumée en échec ($app/$env)::$u n'a pas répondu « $attendu » en ${DELAI} s ; dernière réponse : $dernier. Voir l'Application dans Argo CD (Synced, Healthy, journaux du pod)."
  echecs=$((echecs + 1))
done <<<"$cibles"
[ "$echecs" -eq 0 ]
