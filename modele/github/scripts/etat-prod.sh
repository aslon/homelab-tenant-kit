#!/usr/bin/env bash
# État de la prod d'une version, visible hors du run (workflow publier) : statut « prod » du commit de la version
# (jaune à valider, vert vérifiée, rouge en échec, à côté du commit dans l'historique et sur la page de la release) et
# première ligne des notes de la release ; vérifiée, elle devient la « Latest » des Releases (la version en prod,
# colonne de droite du dépôt). Avec l'URL de la PR prod en dernier argument, le résultat de la fumée (vérifiée ou en
# échec) est aussi commenté sur cette PR : la personne qui l'a fusionnée est prévenue là où elle a agi. Une version
# déjà notée « ✅ En prod depuis le … » garde sa date quand la fumée est rejouée. Jamais d'échec : un état non écrit
# donne un avertissement. Utilise gh (GH_TOKEN : statuses: write, contents: write, pull-requests: write ; GH_REPO).
#   etat-prod.sh attente|verifiee|echec <version> <sha> <release id> <lien : PR prod ou app> [URL de la PR prod]
set -uo pipefail
etat="$1" version="$2" sha="$3" release="$4" lien="$5" pr="${6:-}"
run=""; [ -z "${GITHUB_RUN_ID:-}" ] || run="https://github.com/$GH_REPO/actions/runs/$GITHUB_RUN_ID"
case "$etat" in
  attente) statut=pending description="à valider : fusionnez la PR prod" ligne="⏳ **Prod : à valider** — fusionnez la PR $lien" ;;
  verifiee) statut=success description="en prod, vérifiée" ligne="✅ **En prod depuis le $(TZ=Europe/Paris date '+%d/%m/%Y à %H:%M')** — $lien"
    commentaire="✅ **$version est en prod, vérifiée** : $lien répond la version attendue.${run:+ [Run publier]($run).}" ;;
  echec) statut=failure description="fumée prod en échec" ligne="❌ **Prod : fumée en échec** — ${run:-voir le run publier}"
    commentaire="❌ **$version : la fumée de prod a échoué.** La prod ne répond pas la version attendue : voir Argo CD (état et journaux du pod)${run:+ et le [run publier]($run)}. Corrigez par une nouvelle version, ou revenez en arrière (\`git revert\` de cette PR, ou Actions → promouvoir avec la version précédente)." ;;
  *) echo "état inconnu : $etat" >&2; exit 2 ;;
esac
gh api -X POST "repos/$GH_REPO/statuses/$sha" -f state="$statut" -f context=prod -f "description=$version $description" \
  -f "target_url=$lien" >/dev/null || echo "::warning title=Statut prod non écrit::commit $sha"
corps="$(gh api "repos/$GH_REPO/releases/$release" --jq .body)" || { echo "::warning title=Release $version illisible::"; exit 0; }
avant="$(grep -m1 -E '^(⏳|✅|❌) \*\*' <<<"$corps" || true)"
corps="$(grep -vE '^(⏳|✅|❌) \*\*' <<<"$corps" || true)" # l'état précédent, remplacé
deja=0
if [ "$etat" = verifiee ] && [[ "$avant" == "✅ "* ]]; then ligne="$avant" deja=1; fi # fumée rejouée : la date d'origine reste
latest=(); [ "$etat" != verifiee ] || latest=(-f make_latest=true)
gh api -X PATCH "repos/$GH_REPO/releases/$release" ${latest[@]+"${latest[@]}"} -f "body=$ligne

$corps" >/dev/null || echo "::warning title=Notes de $version non mises à jour::"
if [ -n "$pr" ] && [ "$etat" != attente ] && [ "$deja" = 0 ]; then
  gh pr comment "$pr" --body "$commentaire" >/dev/null || echo "::warning title=PR prod non commentée::$pr"
fi
