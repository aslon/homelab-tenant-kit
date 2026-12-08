#!/usr/bin/env bash
# Approuve le run de CI de la PR de livraison qu'un workflow vient d'ouvrir avec GITHUB_TOKEN (ADR-063). GitHub crée ce
# run (homelab.yml, pull_request) en attente d'approbation (action_required) : sans approbation, ni check ni fusion.
# N'approuve qu'un run unique de .github/workflows/homelab.yml, sur le SHA et la branche de la PR, venu du dépôt
# lui-même (pas d'un fork) et déclenché par github-actions[bot] ; la PR doit être celle du workflow (auteur
# github-actions[bot], même SHA de tête). Sinon : refus, code 1, rien d'approuvé.
# Rien à faire (code 0) : PR vide (rien à livrer), GitHub App posée (sa PR lance la CI d'elle-même), run déjà approuvé.
#   approuver.sh <URL de la PR, ou vide> <SHA de tête poussé>
# Env : GH_TOKEN (GITHUB_TOKEN du job, actions: write), DEPOT (propriétaire/dépôt), AVEC_APP (true : rien à faire) ;
# APPROBATION_ATTENTE (180 s), APPROBATION_PAS (10 s) : attente de l'apparition du run (tests).
set -uo pipefail
url="${1:-}" sha="${2:-}" attente="${APPROBATION_ATTENTE:-180}" pas="${APPROBATION_PAS:-10}"
BOT="github-actions[bot]" WORKFLOW=".github/workflows/homelab.yml"
repli="voir « Livrer avec une GitHub App » dans le guide (usage)"

echo "[1/3] PR à approuver"
[ -n "$url" ] || { echo "Aucune PR ouverte (rien à livrer) : rien à approuver."; exit 0; }
[ "${AVEC_APP:-false}" != true ] || { echo "GitHub App posée : sa PR lance la CI d'elle-même, rien à approuver."; exit 0; }
[[ "$sha" =~ ^[0-9a-f]{40}$ ]] || { echo "::error title=Approbation refusée::SHA de tête invalide : « $sha »."; exit 1; }
num="${url##*/}"
[[ "$num" =~ ^[0-9]+$ ]] || { echo "::error title=Approbation refusée::URL de PR inattendue : $url"; exit 1; }
if ! pr="$(gh api "repos/$DEPOT/pulls/$num" --jq '"\(.head.sha) \(.head.ref) \(.user.login) \(.head.repo.full_name)"')"; then
  echo "::error title=PR illisible::$url : GitHub injoignable ? Relancez le run."; exit 1
fi
read -r pr_sha branche auteur depot_tete <<<"$pr"
[ "$pr_sha" = "$sha" ] || { echo "::error title=Approbation refusée::$url a changé depuis son ouverture (tête $pr_sha, attendu $sha) : rien n'est approuvé."; exit 1; }
[ "$auteur" = "$BOT" ] || { echo "::error title=Approbation refusée::$url n'a pas été ouverte par le workflow (auteur $auteur)."; exit 1; }
[ "$depot_tete" = "$DEPOT" ] || { echo "::error title=Approbation refusée::$url vient d'un autre dépôt ($depot_tete)."; exit 1; }

echo "[2/3] Run en attente (homelab.yml, $branche, ${sha::12})"
# Un run par ligne : id, conclusion, workflow, branche, dépôt de tête, déclencheur. Filtré par SHA côté GitHub, puis
# ici sur tout le reste : jamais « le premier trouvé ».
filtre='.workflow_runs[] | "\(.id) \(.conclusion // "-") \(.path) \(.head_branch) \(.head_repository.full_name) \(.triggering_actor.login)"'
fin=$((SECONDS + attente))
while :; do
  if ! runs="$(gh api "repos/$DEPOT/actions/runs?event=pull_request&head_sha=$sha&per_page=100" --jq "$filtre")"; then
    echo "::error title=Runs illisibles::GitHub injoignable ? Relancez le run."; exit 1
  fi
  siens="$(awk -v w="$WORKFLOW" -v b="$branche" -v d="$DEPOT" -v a="$BOT" '$3 == w && $4 == b && $5 == d && $6 == a' <<<"$runs")"
  if [ -n "$siens" ]; then
    attente_runs="$(awk '$2 == "action_required"' <<<"$siens")"
    if [ -z "$attente_runs" ]; then echo "Run déjà approuvé ou terminé ($(cut -d' ' -f1,2 <<<"$siens" | tr '\n' ' ')) : rien à faire."; exit 0; fi
    n="$(grep -c . <<<"$attente_runs")"
    [ "$n" = 1 ] || { echo "::error title=Approbation refusée::$n runs homelab.yml en attente pour ${sha::12} : un seul attendu, rien n'est approuvé (relancez le run livrer)."; exit 1; }
    break
  fi
  if [ -n "$runs" ] && [ -z "$siens" ] && [ "$SECONDS" -ge "$fin" ]; then
    echo "::error title=Approbation refusée::les runs de ${sha::12} ne correspondent pas à la PR (workflow, branche, dépôt ou déclencheur) : rien n'est approuvé."; exit 1
  fi
  [ "$SECONDS" -lt "$fin" ] || {
    echo "::error title=Aucun run à approuver::aucun run homelab.yml pour $url en ${attente} s. Réglage du dépôt « Allow GitHub Actions to create and approve pull requests » absent, ou GitHub a changé l'approbation : $repli."
    exit 1
  }
  sleep "$pas"
done

echo "[3/3] Approbation"
id="${attente_runs%% *}"
if ! sortie="$(gh api -X POST "repos/$DEPOT/actions/runs/$id/approve" 2>&1)"; then
  echo "::error title=Approbation refusée par GitHub::run $id : $(tail -1 <<<"$sortie"). GitHub a peut-être fermé l'approbation par GITHUB_TOKEN : $repli."
  exit 1
fi
echo "Run $id approuvé : la CI du homelab tourne sur $url."
