#!/usr/bin/env bash
# Ferme les PR de livraison remplacées : toutes les PR ouvertes dont la branche commence par <préfixe>, sauf <branche>,
# avec un commentaire qui renvoie à la nouvelle. Évite qu'une ancienne PR fusionnée après la nouvelle ramène une
# ancienne image. Les branches fermées sont supprimées. Utilise gh (GH_TOKEN).
#   remplacees.sh <préfixe, ex. livraison/hello-dev-> <branche de la nouvelle PR> <URL ou numéro de la nouvelle PR>
set -euo pipefail
prefixe="$1" garder="$2" nouvelle="$3"
# La nouvelle PR est déjà ouverte : une erreur passagère de l'API (HTTP 500 vu le 05/12/2026) ne doit pas faire
# échouer la livraison. Trois essais, puis un avertissement : fermez alors les anciennes PR à la main.
for essai in 1 2 3; do
  if liste="$(gh pr list --state open --base main --limit 100 --json number,headRefName \
    --jq ".[] | select(.headRefName | startswith(\"$prefixe\")) | select(.headRefName != \"$garder\") | .number")"; then
    break
  fi
  [ "$essai" = 3 ] && { echo "::warning title=PR remplacées non fermées::liste des PR indisponible (API GitHub) ; fermez à la main les PR « ${prefixe} » plus anciennes que $nouvelle."; exit 0; }
  sleep $((essai * ${REMPLACEES_PAUSE:-5}))
done
for n in $liste; do
  gh pr close "$n" --delete-branch --comment "Remplacée par $nouvelle (image plus récente)." ||
    { echo "::warning title=PR #$n non fermée::fermez-la à la main, elle est remplacée par $nouvelle."; continue; }
  echo "PR #$n fermée, remplacée par $nouvelle"
done
