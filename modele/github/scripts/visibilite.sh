#!/usr/bin/env bash
# Visibilité de l'image poussée, et ce qu'elle implique, avant la PR dev de livrer.
#   visibilite.sh <ghcr.io/compte/app> <tag> <dossier deploy/<app>>
# Publique : lisible sans identifiant (lecture anonyme du manifeste), donc son contenu (votre code) l'est aussi :
#   avertissement, code 0.
# Privée sans imagePullSecrets dans deploy/ : le cluster ne pourrait pas la télécharger (ImagePullBackOff) : erreur,
#   code 1, livrer s'arrête avant la PR dev (dev garde sa version). Privée avec un jeton déclaré : rien, code 0.
# Visibilité inconnue (ghcr.io injoignable, réponse inattendue) : avertissement, code 0, jamais de blocage sur un doute.
# VISIBILITE=publique|privee|inconnue remplace la lecture réseau (tests).
set -uo pipefail
image="$1" tag="$2" deploy="$3"
guide="https://github.com/aslon/homelab-tenant-kit/blob/main/docs/usage.md#image-publique-ou-privée"

# Lecture anonyme : jeton anonyme de ghcr.io, puis manifeste. Jeton refusé (401, 403 : ce que répond ghcr.io pour une
# image privée, essai B du 08/12/2026) = privée ; manifeste 200 = publique, 401, 403 ou 404 = privée (ghcr.io ne
# distingue pas « privée » d'« absente » sans identifiant, et l'image vient d'être poussée) ; tout le reste = inconnue.
visibilite() {
  local depot="${image#ghcr.io/}" jeton code reponse
  reponse="$(curl -sS --max-time 20 -w '\n%{http_code}' "https://ghcr.io/token?scope=repository:$depot:pull" 2>/dev/null)" || { echo inconnue; return; }
  case "${reponse##*$'\n'}" in 401 | 403) echo privee; return ;; 200) ;; *) echo inconnue; return ;; esac
  jeton="$(sed -nE 's/.*"token":"([^"]+)".*/\1/p' <<<"${reponse%$'\n'*}")"
  [ -n "$jeton" ] || { echo inconnue; return; }
  code="$(curl -sS --max-time 20 -o /dev/null -w '%{http_code}' -H "Authorization: Bearer $jeton" \
    -H 'Accept: application/vnd.oci.image.index.v1+json,application/vnd.oci.image.manifest.v1+json,application/vnd.docker.distribution.manifest.v2+json' \
    "https://ghcr.io/v2/$depot/manifests/$tag" 2>/dev/null)"
  case "$code" in 200) echo publique ;; 401 | 403 | 404) echo privee ;; *) echo inconnue ;; esac
}

v="${VISIBILITE:-$(visibilite)}"
case "$v" in
  publique)
    echo "::warning title=Image publique::$image est publique : son contenu, donc votre code (en clair pour Python ou Node), est lisible par tous. Normal seulement si votre code est public ; sinon passez-la en privée (Package settings) et suivez $guide" ;;
  privee)
    if grep -rqs 'imagePullSecrets' "$deploy"; then
      echo "Image privée, jeton de lecture déclaré (imagePullSecrets) : rien à signaler."
    else
      echo "::error title=Image privée sans jeton::$image est privée et deploy/ ne nomme aucun imagePullSecrets : le cluster ne pourrait pas la télécharger (pod en ImagePullBackOff). Livraison arrêtée avant la PR dev : dev garde sa version. Passez l'image en publique si votre code peut l'être, sinon ajoutez le jeton scellé ($guide), puis relancez ce run (Re-run all jobs)."
      exit 1
    fi ;;
  *)
    echo "::warning title=Visibilité de l'image inconnue::ghcr.io n'a pas répondu comme prévu pour $image:$tag : visibilité non vérifiée, la livraison continue. Si le pod reste en ImagePullBackOff, voir $guide" ;;
esac
exit 0
