#!/usr/bin/env bash
# Ouvre la PR de livraison d'un environnement : commit du seul deploy/<app>/<env>/kustomization.yaml (déjà modifié
# par image.sh) sur la branche livraison/<app>-<env>-<tag>-<8 premiers caractères du digest>, PR « <env>: <app>
# <tag> », puis ferme les PR de livraison plus anciennes du même environnement (remplacees.sh). Fichier inchangé
# (image déjà en place, run relancé) : rien n'est ouvert, url vide, code 0. Reprise après un échec : la branche, nommée
# d'après son contenu, est poussée en force, et la PR encore ouverte de cette branche est réutilisée. Imprime l'URL de
# la PR ; l'écrit aussi dans $GITHUB_OUTPUT (url=…, et sha=… : le commit poussé, que approuver.sh et fusionner.sh
# vérifient) quand il existe. Utilise gh et git (GH_TOKEN, DEPOT =
# propriétaire/dépôt ; PR_DEPOT_GIT, tests : adresse de poussée).
#   pr.sh <app> <env> <corps de la PR> [suffixe du titre, ex. « (v1.4.1) »]
set -euo pipefail
app="$1" env="$2" corps="$3" suffixe="${4:+ $4}"
fichier="deploy/$app/$env/kustomization.yaml"
if git diff --quiet -- "$fichier"; then # déjà cette image : rien à proposer (url vide)
  echo "::notice title=Rien à livrer ($env)::$fichier a déjà cette image." >&2 # jamais sur la sortie : elle porte l'URL
  [ -z "${GITHUB_OUTPUT:-}" ] || printf 'url=\nsha=\n' >>"$GITHUB_OUTPUT"
  exit 0
fi
read -r nom tag digest < <(.github/scripts/image.sh lire "$fichier")
court="${digest#sha256:}"; branche="livraison/$app-$env-$tag-${court:0:8}"
git config user.name "livraison-homelab[bot]"
git config user.email "livraison-homelab@users.noreply.github.com"
git switch -q -c "$branche"
git commit -qm "$env: $app $tag" -- "$fichier" # ce seul fichier, rien d'autre du runner
git push -q --force "${PR_DEPOT_GIT:-https://x-access-token:${GH_TOKEN}@github.com/$DEPOT.git}" "HEAD:refs/heads/$branche"
url="$(gh pr list --head "$branche" --state open --json url --jq '.[0].url // empty')"
if [ -n "$url" ]; then
  echo "::notice title=PR reprise ($env)::$url existait déjà pour cette image : réutilisée." >&2
else
  url="$(gh pr create --head "$branche" --base main --title "$env: $app $tag$suffixe" --body "Image : \`$nom:$tag@$digest\`.

$corps")"
fi
echo "PR : $url" >&2
# Étiquette « livraison » : ces PR restent hors des notes de version (.github/release.yml). Sans échec possible.
gh label create livraison --color ededed --description "PR de livraison (workflows livrer, publier, promouvoir)" >/dev/null 2>&1 || true
gh pr edit "$url" --add-label livraison >/dev/null 2>&1 || echo "::warning title=Étiquette livraison non posée::$url apparaîtra dans les notes de version." >&2
.github/scripts/remplacees.sh "livraison/$app-$env-" "$branche" "$url" >&2
[ -z "${GITHUB_OUTPUT:-}" ] || printf 'url=%s\nsha=%s\n' "$url" "$(git rev-parse HEAD)" >>"$GITHUB_OUTPUT"
echo "$url"
