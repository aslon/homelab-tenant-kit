#!/usr/bin/env bash
# Preuve que dev est vérifié (workflow livrer) : statut « dev » sur le commit livré, vert quand la fumée de dev a
# réellement répondu « ok <tag> », rouge quand elle a échoué ; rien quand elle est sautée (sans smoke: true). C'est ce
# statut que publier lit avant d'ouvrir la PR prod (verifier-version.sh) : le nom des jobs peut changer, pas la preuve.
# Visible à côté du commit, avec le lien du run livrer. Utilise gh (GH_TOKEN : statuses: write ; GH_REPO).
#   etat-dev.sh verifiee|echec <sha du commit livré> <lien du run livrer>
set -uo pipefail
etat="$1" sha="$2" lien="$3"
case "$etat" in
  verifiee) statut=success description="dev vérifiée : sha-${sha::12} répond sur /health" ;;
  echec) statut=failure description="fumée dev en échec" ;;
  *) echo "état inconnu : $etat" >&2; exit 2 ;;
esac
for _ in 1 2 3; do
  gh api -X POST "repos/$GH_REPO/statuses/$sha" -f state="$statut" -f context=dev -f "description=$description" \
    -f "target_url=$lien" >/dev/null && exit 0
  sleep "${ETAT_PAUSE:-5}"
done
# Sans ce statut vert, publier refuserait la version : échec net, à relancer. Un statut rouge non écrit ne bloque rien.
[ "$etat" = verifiee ] || { echo "::warning title=Statut dev non écrit::commit $sha"; exit 0; }
echo "::error title=Statut dev non écrit::commit $sha : dev est vérifiée mais la preuve n'a pas pu être enregistrée (API GitHub). Relancez ce job (Re-run failed jobs)."
exit 1
