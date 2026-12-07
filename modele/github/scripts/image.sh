#!/usr/bin/env bash
# Change l'image d'un environnement dans deploy/<app>/<env>/kustomization.yaml (bloc images:, une seule image), sans
# toucher au reste du fichier ni aux commentaires. Utilisé par les workflows livrer.yml, publier.yml et promouvoir.yml.
#   image.sh fixer  <kustomization.yaml> <newName> <newTag> <sha256:…>
#   image.sh copier <kustomization.yaml source> <kustomization.yaml cible>   (même image : promotion dev → prod)
#   image.sh lire   <kustomization.yaml>                                      (affiche « newName newTag digest »)
set -euo pipefail

lire() {
  local f="$1" n
  n="$(grep -cE '^ +newName:' "$f" || true)"
  [ "$n" = 1 ] || { echo "$f : $n entrée(s) newName dans images:, une seule attendue" >&2; exit 1; }
  local nom tag digest
  nom="$(sed -nE 's/^ +newName: *([^ #]+).*/\1/p' "$f")"
  tag="$(sed -nE 's/^ +newTag: *([^ #]+).*/\1/p' "$f")"
  digest="$(sed -nE 's/^ +digest: *([^ #]+).*/\1/p' "$f")"
  [ -n "$nom" ] && [ -n "$tag" ] && [ -n "$digest" ] || { echo "$f : newName, newTag et digest attendus" >&2; exit 1; }
  echo "$nom $tag $digest"
}

fixer() {
  local f="$1" nom="$2" tag="$3" digest="$4"
  [[ "$nom" =~ ^[a-z0-9]([a-z0-9._/-]*[a-z0-9])?$ ]] || { echo "nom d'image invalide : $nom" >&2; exit 2; }
  [[ "$tag" =~ ^[A-Za-z0-9_][A-Za-z0-9_.-]{0,127}$ && "$tag" != latest ]] || { echo "tag invalide : $tag" >&2; exit 2; }
  [[ "$digest" =~ ^sha256:[0-9a-f]{64}$ ]] || { echo "digest invalide : $digest" >&2; exit 2; }
  lire "$f" >/dev/null
  N="$nom" T="$tag" D="$digest" perl -pi -e '
    s/^( +newName: *)[^ #\n]+/$1$ENV{N}/;
    s/^( +newTag: *)[^ #\n]+/$1$ENV{T}/;
    s/^( +digest: *)[^ #\n]+/$1$ENV{D}/;' "$f"
  [ "$(lire "$f")" = "$nom $tag $digest" ] || { echo "$f : remplacement incomplet" >&2; exit 1; }
}

case "${1:-}" in
  lire) lire "$2" ;;
  fixer) fixer "$2" "$3" "$4" "$5" ;;
  copier) read -r nom tag digest < <(lire "$2"); fixer "$3" "$nom" "$tag" "$digest" ;;
  *) echo "usage : image.sh fixer <fichier> <nom> <tag> <digest> | copier <source> <cible> | lire <fichier>" >&2; exit 2 ;;
esac
