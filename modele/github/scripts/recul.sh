#!/usr/bin/env bash
# Refuse de livrer en dev un commit plus ancien que celui qui y tourne (workflow livrer) : relancer un vieux run
# ferait reculer dev et la version proposée, sans le dire. Un retour arrière se fait par git revert (nouveau commit).
# Rien à comparer, donc accepté : dev a encore l'image d'origine du modèle, ou un tag posé à la main.
# Demande l'historique complet (checkout avec fetch-depth: 0).
#   recul.sh <kustomization.yaml de dev> <sha du commit à livrer>
set -euo pipefail
fichier="$1" sha="$2"
read -r _ tag _ < <(.github/scripts/image.sh lire "$fichier")
[[ "$tag" =~ ^sha-([0-9a-f]{12})$ ]] || exit 0
actuel="$(git rev-parse -q --verify "${BASH_REMATCH[1]}^{commit}" 2>/dev/null)" || exit 0
[ "$actuel" != "$sha" ] || exit 0
if git merge-base --is-ancestor "$sha" "$actuel" 2>/dev/null; then
  echo "::error title=Commit plus ancien que dev::sha-${sha::12} est plus ancien que ce qui tourne en dev ($tag) : ce run est dépassé, rien n'est livré. Pour revenir en arrière : git revert sur main, qui relance livrer."
  exit 1
fi
