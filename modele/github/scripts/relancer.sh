#!/usr/bin/env bash
# Filtre des environnements que le workflow fumee doit vérifier lui-même : lit des couples « app env » sur l'entrée
# standard et n'imprime que ceux qu'aucun autre run ne vérifie. La décision se prend sur les faits (le tag présent
# dans deploy/<app>/<env>/kustomization.yaml et les runs du dépôt), jamais sur le titre du commit fusionné : elle vaut
# donc pour un squash, un « merge commit » ou une fusion à la main.
#   - dev : un run livrer du commit de ce tag est en cours → il fait la fumée de dev (et pose le statut « dev ») :
#     couple retiré. Sinon (PR « dev: » fusionnée à la main, sans GitHub App ou après un échec) : gardé.
#   - prod : un run publier existe pour le commit de ce tag et a ouvert une PR prod → son job « fumée prod » est
#     relancé, pour que la mise en prod tienne sur un graphe et que l'état de la version soit tenu : couple retiré.
#     Vaut aussi pour une PR de promouvoir avec version (retour arrière). Sinon (promouvoir sans version, run de plus
#     de 30 jours, API en erreur) : gardé.
# Jamais d'échec : dans le doute, le couple est gardé et fumee fait le test. Utilise gh (GH_TOKEN avec actions: write,
# GH_REPO = propriétaire/dépôt). Les noms de jobs « PR prod… » et « fumée prod… » sont ceux de publier.yml.
#   fumee.sh … --lister | relancer.sh
set -uo pipefail
pas="${RELANCE_PAS:-10}"
note() { echo "::notice title=$1::$2" >&2; }

commit_du_tag() { # 12 caractères du commit, ou rien si le tag n'est pas un sha-<12>
  local t=""
  read -r _ t _ < <(.github/scripts/image.sh lire "deploy/$1/$2/kustomization.yaml" 2>/dev/null)
  [[ "$t" =~ ^sha-([0-9a-f]{12})$ ]] && echo "${BASH_REMATCH[1]}"
}

livrer_en_cours() { # livrer_en_cours <court> : vrai si un run livrer de ce commit n'est pas terminé
  local n
  n="$(gh run list --workflow livrer.yml --limit 50 --json headSha,status \
    --jq "[.[] | select((.headSha | startswith(\"$1\")) and .status != \"completed\")] | length" 2>/dev/null)" || return 1
  [ "${n:-0}" -gt 0 ] 2>/dev/null
}

relance_publier() { # relance_publier <app> <court> : vrai si la fumée prod est relancée dans le run publier
  local app="$1" court="$2" run etat="" jobs job
  run="$(gh run list --workflow publier.yml --limit 100 --json databaseId,headSha \
    --jq "[.[] | select(.headSha | startswith(\"$court\"))][0].databaseId // empty" 2>/dev/null)" || return 1
  [ -n "$run" ] || return 1 # aucun run publier pour ce commit : promouvoir sans version, changement à la main
  # Le run se termine quelques secondes après avoir ouvert la PR prod : l'attendre, 3 minutes au plus.
  for _ in $(seq 18); do
    etat="$(gh api "repos/$GH_REPO/actions/runs/$run" --jq .status 2>/dev/null)" || return 1
    [ "$etat" = completed ] && break
    sleep "$pas"
  done
  [ "$etat" = completed ] || { note "Fumée prod hors du run publier" "run $run toujours en cours ; le test est fait par ce workflow."; return 1; }
  jobs="$(gh api "repos/$GH_REPO/actions/runs/$run/jobs" --jq '.jobs' 2>/dev/null)" || return 1
  [ "$(jq -r '[.[] | select(.name | startswith("PR prod"))][0].conclusion // empty' <<<"$jobs")" = success ] || return 1
  job="$(jq -r '[.[] | select(.name | startswith("fumée prod"))][0].id // empty' <<<"$jobs")"
  [ -n "$job" ] || return 1
  gh api -X POST "repos/$GH_REPO/actions/jobs/$job/rerun" >/dev/null 2>&1 ||
    { note "Fumée prod hors du run publier" "relance du run $run refusée (plus de 30 jours ?) ; le test est fait par ce workflow."; return 1; }
  note "Fumée prod dans le run publier" "$app sha-$court : job relancé dans https://github.com/$GH_REPO/actions/runs/$run"
}

while read -r app env; do
  [ -n "${app:-}" ] && [ -n "${env:-}" ] || continue
  court="$(commit_du_tag "$app" "$env")" || court=""
  if [ -n "$court" ]; then
    case "$env" in
      dev) if livrer_en_cours "$court"; then note "Fumée dev dans le run livrer" "$app sha-$court : le run livrer en cours la fait."; continue; fi ;;
      prod) if relance_publier "$app" "$court"; then continue; fi ;;
    esac
  fi
  echo "$app $env"
done
