#!/usr/bin/env bash
# Visibilité de l'image poussée, et ce qu'elle implique : avertissement GitHub (::warning::), jamais d'échec.
#   visibilite.sh <ghcr.io/compte/app> <tag> <dossier deploy/<app>>
# Publique : lisible sans identifiant (lecture anonyme du manifeste), donc son contenu (votre code) l'est aussi.
# Privée : le cluster ne la télécharge qu'avec un jeton scellé nommé dans imagePullSecrets.
# VISIBILITE=publique|privee remplace la lecture réseau (tests).
set -uo pipefail
image="$1" tag="$2" deploy="$3"
guide="https://github.com/aslon/homelab-tenant-kit/blob/main/docs/usage.md#image-publique-ou-privée"

visibilite() {
  local depot="${image#ghcr.io/}" jeton
  jeton="$(curl -fsS "https://ghcr.io/token?scope=repository:$depot:pull" 2>/dev/null | sed -nE 's/.*"token":"([^"]+)".*/\1/p')"
  [ -n "$jeton" ] && curl -fsS -o /dev/null -H "Authorization: Bearer $jeton" \
    -H 'Accept: application/vnd.oci.image.index.v1+json,application/vnd.oci.image.manifest.v1+json,application/vnd.docker.distribution.manifest.v2+json' \
    "https://ghcr.io/v2/$depot/manifests/$tag" 2>/dev/null && echo publique || echo privee
}

v="${VISIBILITE:-$(visibilite)}"
if [ "$v" = publique ]; then
  echo "::warning title=Image publique::$image est publique : son contenu, donc votre code (en clair pour Python ou Node), est lisible par tous. Normal seulement si votre code est public ; sinon passez-la en privée (Package settings) et suivez $guide"
elif grep -rqs 'imagePullSecrets' "$deploy"; then
  echo "Image privée, jeton de lecture déclaré (imagePullSecrets) : rien à signaler."
else
  echo "::warning title=Image privée sans jeton::$image est privée et deploy/ ne nomme aucun imagePullSecrets : le cluster ne pourra pas la télécharger (pod en ImagePullBackOff). Passez-la en publique si votre code peut l'être, sinon ajoutez le jeton scellé : $guide"
fi
exit 0
