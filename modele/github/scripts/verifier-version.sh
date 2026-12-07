#!/usr/bin/env bash
# Vérifie qu'une release publiée peut partir en prod (workflow publier) : son numéro est vX.Y.Z, son commit a une
# image sha-<12> sur le registre, c'est elle qui est en dev (même tag, même digest), et ce commit porte le statut
# « dev » vert posé par livrer après une fumée de dev réussie (etat-dev.sh).
#   - Refus établi (mauvais numéro, pas d'image, pas la version de dev, dev non vérifiée) : release remise en
#     brouillon, tag supprimé, erreur expliquée (aucune version publiée sans prod).
#   - Vérification impossible (API ou registre en erreur) : échec simple, rien n'est défait, à relancer.
#   - Version déjà passée par ici (statut « prod » sur son commit) ou déjà en prod : acceptée sans la comparer à dev,
#     qui a pu avancer depuis. Un run relancé en entier ne dépublie donc jamais une version en prod.
# Si tout va bien : nom, tag, digest et run livrer dans $GITHUB_OUTPUT, et la version ajoutée comme second nom de la
# même image (même digest, sans reconstruire). Utilise gh (GH_TOKEN : contents: write, statuses: read ; GH_REPO),
# docker connecté au registre, et le dépôt à jour de main (deploy/).
#   APP=… VERSION=v1.4.1 SHA=<commit tagué> RELEASE_ID=… OWNER=… verifier-version.sh
set -euo pipefail
court="${SHA::12}" nom="ghcr.io/$(tr "[:upper:]" "[:lower:]" <<<"$OWNER")/$APP"
tag="sha-$court"

technique() {
  echo "::error title=Vérification de $VERSION impossible::$1 Rien n'est défait : la release reste publiée, sans PR prod. Relancez ce run (Re-run all jobs)."
  exit 1
}
refuser() {
  echo "::error title=Version $VERSION refusée::$1 La release est remise en brouillon et son tag supprimé : corrigez, puis publiez-la de nouveau (Releases)."
  gh api -X PATCH "repos/$GH_REPO/releases/$RELEASE_ID" -F draft=true >/dev/null || echo "::warning::release non remise en brouillon : faites-le à la main."
  gh api -X DELETE "repos/$GH_REPO/git/refs/tags/$VERSION" >/dev/null || echo "::warning::tag $VERSION non supprimé : supprimez-le à la main."
  exit 1
}
trap 'technique "Erreur inattendue (verifier-version.sh, ligne $LINENO)."' ERR

[[ "$VERSION" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] ||
  refuser "Numéro attendu au format vX.Y.Z (par exemple v1.4.1), pas « $VERSION »."

statuts="$(gh api "repos/$GH_REPO/commits/$SHA/statuses?per_page=100")" || technique "Statuts du commit $court illisibles (API GitHub)."
etat_dev="$(jq -r '[.[] | select(.context == "dev")][0].state // empty' <<<"$statuts")"
run_dev="$(jq -r '[.[] | select(.context == "dev")][0].target_url // empty' <<<"$statuts")"; run_dev="${run_dev##*/}"
etat_prod="$(jq -r '[.[] | select(.context == "prod")][0].state // empty' <<<"$statuts")"
read -r _ tag_dev digest_dev < <(.github/scripts/image.sh lire "deploy/$APP/dev/kustomization.yaml")
read -r _ tag_prod digest_prod < <(.github/scripts/image.sh lire "deploy/$APP/prod/kustomization.yaml")

if sortie="$(docker buildx imagetools inspect "$nom:$tag" --format '{{json .Manifest}}' 2>&1)"; then
  digest="$(jq -r '.digest // empty' <<<"$sortie" 2>/dev/null || true)"
else
  grep -qiE 'not found|manifest unknown|name unknown' <<<"$sortie" ||
    technique "Registre illisible pour $nom:$tag : $(head -1 <<<"$sortie")."
  digest=""
fi

deja=""
[ -z "$etat_prod" ] || deja="déjà passée par publier (statut prod : $etat_prod)"
[ "$tag_prod" != "$tag" ] || [ "$digest_prod" != "$digest" ] || deja="déjà en prod"
if [ -n "$deja" ]; then
  [[ "$digest" =~ ^sha256:[0-9a-f]{64}$ ]] || technique "Image $nom:$tag introuvable alors que la version est $deja."
  echo "::notice title=Version $VERSION $deja::pas de nouvelle comparaison à dev (run relancé)."
else
  [[ "$digest" =~ ^sha256:[0-9a-f]{64}$ ]] ||
    refuser "Aucune image $nom:$tag : le commit ${court} de la release n'a pas été construit par livrer (cible changée à la main ?)."
  [ "$tag_dev" = "$tag" ] && [ "$digest_dev" = "$digest" ] ||
    refuser "Dev a $tag_dev, pas $tag : seule la version qui tourne en dev peut partir en prod (dev a bougé depuis le brouillon ?)."
  [ "$etat_dev" = success ] ||
    refuser "Le commit ${court} n'a pas le statut « dev » vert : sa fumée de dev n'a pas réussi, ou a été sautée (sans smoke: true, dev n'est pas vérifiable : passez par Actions → promouvoir)."
fi

# Badge « Latest » des Releases = la version en prod : GitHub vient de le donner à cette version, pas encore en prod ;
# il revient à la release qui tourne en prod (la fumée prod le rendra à celle-ci). Sans release en prod : inchangé.
if [ "$tag_prod" != "$tag" ]; then
  for v in $(gh api "repos/$GH_REPO/releases?per_page=20" --jq '.[] | select(.draft | not) | "\(.id),\(.tag_name)"' 2>/dev/null || true); do
    [ "${v#*,}" != "$VERSION" ] || continue
    c="$(gh api "repos/$GH_REPO/commits/${v#*,}" --jq .sha 2>/dev/null)" || continue
    if [ "sha-${c::12}" = "$tag_prod" ]; then
      gh api -X PATCH "repos/$GH_REPO/releases/${v%%,*}" -f make_latest=true >/dev/null 2>&1 || true
      break
    fi
  done
fi

docker buildx imagetools create -t "$nom:$VERSION" "$nom:$tag@$digest" >/dev/null 2>&1 ||
  echo "::warning title=Nom $VERSION non ajouté à l'image::$nom:$tag reste la seule référence (sans effet sur le déploiement)."
[ -z "${GITHUB_OUTPUT:-}" ] || printf 'nom=%s\ntag=%s\ndigest=%s\nrun_dev=%s\n' "$nom" "$tag" "$digest" "$run_dev" >>"$GITHUB_OUTPUT"
echo "Version $VERSION = $nom:$tag@$digest, vérifiée en dev (run livrer ${run_dev:-inconnu})."
