#!/usr/bin/env bash
# Fusionne une PR de livraison dès que ses checks sont verts (dont homelab / verifier, qui valide deploy/ avant
# qu'Argo CD ne le lise) : attend que les checks apparaissent (3 min au plus), les suit, puis fusionne (squash).
# Un check en échec : la PR reste ouverte, code 1. Lecture des checks avec GH_TOKEN_LECTURE (GITHUB_TOKEN du job),
# fusion avec GH_TOKEN (la GitHub App).
#   fusionner.sh <URL de la PR>
# FUSION_ATTENTE (tests) : secondes d'attente de l'apparition des checks (180) ; FUSION_PAS : intervalle (10).
set -uo pipefail
url="$1" attente="${FUSION_ATTENTE:-180}" pas="${FUSION_PAS:-10}"
lire() { GH_TOKEN="${GH_TOKEN_LECTURE:-$GH_TOKEN}" gh "$@"; }

fin=$((SECONDS + attente))
until [ -n "$(lire pr checks "$url" --json name --jq '.[].name' 2>/dev/null)" ]; do
  [ "$SECONDS" -lt "$fin" ] || {
    echo "::error title=Aucun check sur la PR::$url n'a reçu aucun check en ${attente} s : la CI du homelab n'a pas démarré (workflow homelab désactivé, ou Actions saturé ?). PR laissée ouverte."
    exit 1
  }
  sleep "$pas"
done
if ! lire pr checks "$url" --watch --fail-fast --interval "$pas" >&2; then
  echo "::error title=Check en échec::$url : un check est rouge (voir la PR). Rien n'est déployé ; corrigez puis relivrez."
  exit 1
fi
gh pr merge "$url" --squash --delete-branch || { echo "::error title=Fusion impossible::$url : checks verts mais fusion refusée (conflit, règle du dépôt ?)."; exit 1; }
echo "Fusionnée : $url"
