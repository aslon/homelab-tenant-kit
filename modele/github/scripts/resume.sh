#!/usr/bin/env bash
# Résumé d'un run sous son graphe, dans l'ordre de lecture donné : d'abord ce qu'il y a à faire (version à publier, PR
# prod à fusionner), puis les tests, les fumées, l'image en dernier. Écrit par le dernier job du run (livrer :
# « version proposée » ; publier : « PR prod ouverte », puis « fumée prod » après la fusion), en annotations, dans cet
# ordre, et en tableau dans le résumé du run. Une étape au texte vide est omise.
#   resume.sh <titre> "<étape>|<résultat>" …
set -euo pipefail
titre="$1"; shift
lignes=()
for l in "$@"; do [ -z "${l#*|}" ] || lignes+=("$l"); done
for l in "${lignes[@]}"; do echo "::notice title=${l%%|*}::${l#*|}"; done
[ -z "${GITHUB_STEP_SUMMARY:-}" ] || {
  printf '### %s\n\n| Étape | Résultat |\n|---|---|\n' "$titre"
  for l in "${lignes[@]}"; do printf '| **%s** | %s |\n' "${l%%|*}" "${l#*|}"; done
} >>"$GITHUB_STEP_SUMMARY"
