#!/usr/bin/env bash
# Tests de l'app (python -m unittest, dans app/) avec leur bilan : réussis, sautés, en échec. Le bilan s'affiche sous
# le graphe du run (annotation et résumé), une case du graphe ne pouvant montrer que le nom, l'état et la durée du job.
# TESTS_RESUME=0 (livrer) : en cas de succès, ni annotation ni résumé, le bilan va dans $GITHUB_OUTPUT (bilan=« réussis
# sautés échecs total ») pour le résumé de fin de run (resume.sh). Code de sortie : celui des tests. Autre langage :
# remplacez la commande et la lecture du bilan.
#   tests.sh
set -uo pipefail
cd app || exit 1
sortie="$(PYTHONDONTWRITEBYTECODE=1 python3 -m unittest -v 2>&1)"; code=$?
echo "$sortie"
total="$(grep -oE '^Ran [0-9]+ test' <<<"$sortie" | grep -oE '[0-9]+' || echo 0)"
fin="$(grep -E '^(OK|FAILED)' <<<"$sortie" | tail -1)"
compte() { grep -oE "$1=[0-9]+" <<<"$fin" | grep -oE '[0-9]+' || echo 0; }
sautes="$(compte skipped)"
echecs=$(($(compte failures) + $(compte errors) + $(compte 'unexpected successes')))
reussis=$((total - sautes - echecs))
[ "$code" -eq 0 ] || [ "$echecs" -gt 0 ] || echecs=1 # tests qui ne se chargent pas : échec sans bilan
bilan="$reussis réussis, $sautes sautés, $echecs en échec (sur $total)"
[ -z "${GITHUB_OUTPUT:-}" ] || echo "bilan=$reussis $sautes $echecs $total" >>"$GITHUB_OUTPUT"
if [ "$code" -ne 0 ]; then echo "::error title=Tests de l'app::$bilan"
elif [ "${TESTS_RESUME:-1}" = 0 ]; then exit 0
else echo "::notice title=Tests de l'app::$bilan"; fi
[ -z "${GITHUB_STEP_SUMMARY:-}" ] || printf '### Tests de l'"'"'app\n\n| Réussis | Sautés | En échec | Total |\n|---|---|---|---|\n| %s | %s | %s | %s |\n' \
  "$reussis" "$sautes" "$echecs" "$total" >>"$GITHUB_STEP_SUMMARY"
exit "$code"
