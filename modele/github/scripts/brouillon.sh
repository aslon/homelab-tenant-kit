#!/usr/bin/env bash
# Tient à jour l'unique brouillon de release après chaque livraison vérifiée en dev : sa cible devient le commit livré
# (celui dont l'image tourne en dev), ses notes la liste des PR depuis la dernière version publiée. Numéro proposé :
# dernière version publiée + 1 sur la correction (v1.4.0 → v1.4.1), v1.0.0 s'il n'y en a pas ; un numéro changé à la
# main dans le brouillon est gardé. Publier ce brouillon (Releases → Publish) lance le workflow publier (prod).
# Imprime « <numéro> <lien du formulaire de publication> ». Utilise gh (GH_TOKEN avec contents: write, GH_REPO = propriétaire/dépôt).
#   brouillon.sh <sha du commit livré>
set -euo pipefail
sha="$1"
[[ "$sha" =~ ^[0-9a-f]{40}$ ]] || { echo "sha de commit attendu : $sha" >&2; exit 2; }
releases="$(gh api "repos/$GH_REPO/releases?per_page=100")"
dernier="$(jq -r '[.[] | select(.draft | not) | .tag_name | select(test("^v[0-9]+\\.[0-9]+\\.[0-9]+$"))] | .[]' <<<"$releases" |
  sort -V | tail -1)"
if [ -n "$dernier" ]; then
  IFS=. read -r maj min cor <<<"${dernier#v}"; propose="v$maj.$min.$((cor + 1))"
else
  propose="v1.0.0"
fi
brouillon="$(jq -c '[.[] | select(.draft)] | sort_by(.created_at) | last // empty' <<<"$releases")"
version=""; [ -z "$brouillon" ] || version="$(jq -r '.tag_name // empty' <<<"$brouillon")"
[[ "$version" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || version="$propose" # brouillon absent, ou numéro illisible
# Numéro déjà dépassé (une version plus récente a été publiée depuis) : on repart de la proposition.
[ -z "$dernier" ] || [ "$(printf '%s\n' "$dernier" "$version" | sort -V | tail -1)" != "$dernier" ] || version="$propose"
args=(-f "tag_name=$version" -f "target_commitish=$sha")
[ -z "$dernier" ] || args+=(-f "previous_tag_name=$dernier")
notes="$(gh api -X POST "repos/$GH_REPO/releases/generate-notes" "${args[@]}" --jq .body)"
if [ -n "$brouillon" ]; then
  page="$(gh api -X PATCH "repos/$GH_REPO/releases/$(jq -r .id <<<"$brouillon")" -f "tag_name=$version" -f "name=$version" \
    -f "target_commitish=$sha" -f "body=$notes" --jq .html_url)"
  # Autres brouillons (publication refusée, remise en brouillon) : supprimés, un seul brouillon à la fois.
  for id in $(jq -r --argjson garde "$(jq .id <<<"$brouillon")" '.[] | select(.draft and .id != $garde) | .id' <<<"$releases"); do
    gh api -X DELETE "repos/$GH_REPO/releases/$id" >/dev/null || true
  done
else
  page="$(gh api -X POST "repos/$GH_REPO/releases" -f "tag_name=$version" -f "name=$version" -f "target_commitish=$sha" \
    -f "body=$notes" -F draft=true --jq .html_url)"
fi
# Formulaire d'édition du brouillon : numéro modifiable, bouton « Publish release » en bas (publier = lancer la prod).
echo "$version $(sed 's#/releases/tag/#/releases/edit/#' <<<"$page")"
