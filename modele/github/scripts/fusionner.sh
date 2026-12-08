#!/usr/bin/env bash
# Fusionne une PR de livraison dès que ses checks sont verts (dont homelab / verifier, qui valide deploy/ avant
# qu'Argo CD ne le lise) : attend que les checks apparaissent (3 min au plus), les suit, puis fusionne (squash).
# Un check en échec : la PR reste ouverte, code 1. Lecture des checks avec GH_TOKEN_LECTURE (GITHUB_TOKEN du job),
# fusion avec GH_TOKEN (la GitHub App, ou GITHUB_TOKEN après approuver.sh, ADR-063). La fusion ne vise que le SHA
# poussé et vérifié (--match-head-commit) : un commit ajouté entre-temps la fait refuser.
#   fusionner.sh <URL de la PR, ou vide : rien à fusionner> <SHA de tête>
# FUSION_ATTENTE (tests) : secondes d'attente de l'apparition des checks (180) ; FUSION_PAS : intervalle (10).
set -uo pipefail
url="${1:-}" sha="${2:-}" attente="${FUSION_ATTENTE:-180}" pas="${FUSION_PAS:-10}"
lire() { GH_TOKEN="${GH_TOKEN_LECTURE:-$GH_TOKEN}" gh "$@"; }
[ -n "$url" ] || { echo "Aucune PR ouverte (rien à livrer) : rien à fusionner."; exit 0; }
[[ "$sha" =~ ^[0-9a-f]{40}$ ]] || { echo "::error title=Fusion impossible::SHA de tête invalide : « $sha »."; exit 1; }

fin=$((SECONDS + attente))
# L'erreur de lecture est gardée : un droit manquant (actions: read sur un dépôt privé) ne passe plus pour « aucun check ».
until noms="$(lire pr checks "$url" --json name --jq '.[].name' 2>"${TMPDIR:-/tmp}/fusionner.err")" && [ -n "$noms" ]; do
  [ "$SECONDS" -lt "$fin" ] || {
    err="$(grep -v '^$' "${TMPDIR:-/tmp}/fusionner.err" 2>/dev/null | tail -1)"
    if [ -n "$err" ] && ! grep -q 'no checks reported' <<<"$err"; then
      echo "::error title=Checks illisibles::$url : lecture des checks refusée en ${attente} s : $err (permissions du job fusion : checks, statuses et actions en lecture). PR laissée ouverte."
    else
      echo "::error title=Aucun check sur la PR::$url n'a reçu aucun check en ${attente} s : la CI du homelab n'a pas démarré (workflow homelab désactivé, run non approuvé, ou Actions saturé ?). PR laissée ouverte."
    fi
    exit 1
  }
  sleep "$pas"
done
if ! lire pr checks "$url" --watch --fail-fast --interval "$pas" >&2; then
  echo "::error title=Check en échec::$url : un check est rouge (voir la PR). Rien n'est déployé ; corrigez puis relivrez."
  exit 1
fi
gh pr merge "$url" --squash --delete-branch --match-head-commit "$sha" || { echo "::error title=Fusion impossible::$url : checks verts mais fusion refusée (conflit, règle du dépôt, ou commit ajouté depuis la vérification ?)."; exit 1; }
echo "Fusionnée : $url"
