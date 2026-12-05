#!/usr/bin/env bash
# Consignes des assistants de code (modele/AGENTS.md du kit) : compare l'AGENTS.md à la racine du dépôt de l'équipe à
# celui de la version du kit utilisée par la CI. Absent ou différent : avertissement GitHub (::warning::) avec la
# commande de mise à jour ; jamais d'échec, la CI reste celle des règles.
#   agents.sh <racine du dépôt de l'équipe> <dossier du kit> <version du kit (SHA ou tag)>
set -uo pipefail
depot="$1" kit="$2" version="$3"
ref="$kit/modele/AGENTS.md"
url="https://raw.githubusercontent.com/aslon/homelab-tenant-kit/$version/modele"
maj="curl -fsSL $url/AGENTS.md -o AGENTS.md ; et si CLAUDE.md manque : curl -fsSL $url/CLAUDE.md -o CLAUDE.md"
if [ ! -f "$ref" ]; then
  echo "kit sans modele/AGENTS.md : rien à comparer"
elif [ ! -f "$depot/AGENTS.md" ]; then
  echo "::warning title=AGENTS.md absent::Consignes des assistants de code absentes du dépôt. Pour les ajouter : $maj"
elif ! cmp -s "$ref" "$depot/AGENTS.md"; then
  echo "::warning title=AGENTS.md à mettre à jour::AGENTS.md diffère de celui du kit ($version). Ne pas le modifier à la main (vos consignes vont dans CLAUDE.md). Pour le remettre à jour : $maj"
else
  echo "AGENTS.md à jour (kit $version)"
fi
exit 0
