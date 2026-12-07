#!/usr/bin/env bash
# Chaîne de livraison du modèle (.github/ : workflows, scripts, Dependabot, notes de release) : compare celle du dépôt
# d'un projet à celle du modèle, à la version du kit utilisée par sa CI, et la met à jour.
#   modele.sh verifier <racine du dépôt> <dossier du kit> <version du kit> [projet]
#       CI : avertissement GitHub (::warning::) avec la commande de mise à jour ; jamais d'échec, la CI reste celle
#       des règles.
#   modele.sh maj <version du kit> [--tout]
#       à la racine du dépôt du projet : remplace les fichiers en retard et ajoute ceux qui manquent, à vos noms
#       (projet, app), en gardant vos versions d'actions (uses: …@sha). Un fichier adapté chez vous n'est pas touché,
#       sauf avec --tout. Rien n'est commité : relisez git diff.
# Un fichier est « en retard » quand il est identique à une ancienne version du modèle (historique git du kit, dossier
# modele/github), aux noms du projet et aux versions d'actions près. S'il ne correspond à aucune version, il est
# « adapté » : modifié chez vous, ou copié avant le kit v1.11.0, le premier qui porte le modèle.
# Compatible bash 3.2 (macOS) : ni tableau associatif ni mapfile. Tout est dans des fonctions : lancé par
# « curl … | bash », le script est lu en entier avant de s'exécuter.
# HOMELAB_KIT_URL : dépôt du kit à la place de GitHub (tests hors ligne).
set -uo pipefail

KIT_URL="${HOMELAB_KIT_URL:-https://github.com/aslon/homelab-tenant-kit}"
BRUT="https://raw.githubusercontent.com/aslon/homelab-tenant-kit"
REF=modele/github
DEPOT=""; KIT=""; VERSION=""; TEAM=""; APP=""

usage() {
  echo "usage: modele.sh verifier <racine du dépôt> <dossier du kit> <version du kit> [projet]" >&2
  echo "       modele.sh maj <version du kit> [--tout]" >&2
  exit 2
}

# Les versions d'actions (uses: x@sha # vN) bougent par Dependabot, chez l'équipe comme dans le modèle : hors comparaison.
sans_versions() { perl -pe 's/^(\s*(?:-\s*)?uses:\s*[^@\s]+)@\S+.*$/$1/'; }
# Les mêmes remplacements que init.sh du modèle (mot entier).
aux_noms() { T="$TEAM" A="$APP" perl -pe 's/\bmonprojet\b/$ENV{T}/g; s/\bhello\b/$ENV{A}/g'; }
fichiers() { (cd "$KIT/$REF" && find . -type f | sed 's|^\./||' | LC_ALL=C sort); }

# noms [projet] : projet (donné, sinon lu dans homelab.yml) et app (APP: de livrer.yml, sinon le seul dossier de deploy/).
noms() {
  TEAM="${1:-}"
  [ -n "$TEAM" ] || TEAM="$(sed -n 's/^ *team: *\([a-z0-9]*\).*/\1/p' "$DEPOT/.github/workflows/homelab.yml" 2>/dev/null | head -1)"
  APP="$(sed -n 's/^  APP: *\([a-z0-9-]*\).*/\1/p' "$DEPOT/.github/workflows/livrer.yml" 2>/dev/null | head -1)"
  if [ -z "$APP" ]; then
    set -- "$DEPOT"/deploy/*/
    if [ $# -eq 1 ] && [ -d "$1" ]; then APP="$(basename "$1")"; fi
  fi
  [ -n "$TEAM" ] && [ -n "$APP" ]
}

# etat <fichier, relatif à .github> : a_jour, absent, retard ou adapte.
etat() {
  local f="$1" lui c
  [ -f "$DEPOT/.github/$f" ] || { echo absent; return; }
  lui="$(sans_versions <"$DEPOT/.github/$f")"
  if [ "$lui" = "$(aux_noms <"$KIT/$REF/$f" | sans_versions)" ]; then echo a_jour; return; fi
  for c in $(git -C "$KIT" log --format=%H -- "$REF/$f" 2>/dev/null); do
    if [ "$lui" = "$(git -C "$KIT" show "$c:$REF/$f" 2>/dev/null | aux_noms | sans_versions)" ]; then echo retard; return; fi
  done
  echo adapte
}

# classer : remplit RETARD et ADAPTE (un fichier par ligne) ; un fichier absent compte en retard.
classer() {
  local f
  RETARD=""; ADAPTE=""
  while IFS= read -r f; do
    case "$(etat "$f")" in
      absent | retard) RETARD="$RETARD$f"$'\n' ;;
      adapte) ADAPTE="$ADAPTE$f"$'\n' ;;
    esac
  done < <(fichiers)
}
en_ligne() { printf '%s' "$1" | tr '\n' ' ' | sed 's/ $//; s/ /, /g'; }
nombre() { printf '%s' "$1" | grep -c . || true; }

verifier() {
  [ $# -ge 3 ] || usage
  DEPOT="$1"; KIT="$2"; VERSION="$3"
  local cmd="curl -fsSL $BRUT/$VERSION/modele.sh | bash -s -- maj $VERSION"
  if [ ! -d "$KIT/$REF" ]; then echo "kit sans $REF : rien à comparer"; return 0; fi
  if [ ! -f "$DEPOT/.github/workflows/livrer.yml" ]; then echo "dépôt sans la chaîne de livraison du modèle : rien à comparer"; return 0; fi
  if ! noms "${4:-}"; then echo "projet ou app introuvable dans .github/workflows : chaîne de livraison non comparée"; return 0; fi
  classer
  if [ -n "$RETARD" ]; then
    echo "::warning title=Chaîne de livraison à mettre à jour::$(nombre "$RETARD") fichier(s) de .github/ en retard sur le modèle (kit $VERSION) : $(en_ligne "$RETARD"). Pour les mettre à jour, à la racine du dépôt, sur une branche : $cmd ; puis relisez git diff et ouvrez une PR. Vos fichiers adaptés ne sont pas touchés."
  else
    echo "Chaîne de livraison à jour (kit $VERSION)"
  fi
  if [ -n "$ADAPTE" ]; then
    echo "Fichiers de .github/ différents du modèle, sans être une de ses anciennes versions (adaptés chez vous, ou copiés avant le kit v1.11.0) : $(en_ligne "$ADAPTE")."
    echo "Ils ne sont ni signalés ni mis à jour. Pour les remplacer par ceux du modèle : $cmd --tout"
  fi
  return 0
}

# ecrire <fichier> : celui du modèle, à vos noms ; chaque action garde la version que votre fichier avait déjà.
ecrire() {
  local f="$1" cible="$DEPOT/.github/$1"
  mkdir -p "$(dirname "$cible")"
  aux_noms <"$KIT/$REF/$f" >"$TMP/nouveau"
  perl -e '
    my ($ancien, $nouveau) = @ARGV; my %v;
    if (open my $a, "<", $ancien) { while (<$a>) { $v{$1} //= $2 if /^\s*(?:-\s*)?uses:\s*([^@\s]+)(@\S+.*)$/ } }
    open my $n, "<", $nouveau or die "$nouveau : $!";
    while (<$n>) {
      if (/^(\s*(?:-\s*)?uses:\s*)([^@\s]+)@\S+.*$/ && exists $v{$2}) { print "$1$2$v{$2}\n" } else { print }
    }' "$cible" "$TMP/nouveau" | sed "s|@VERSION_DU_KIT|@$VERSION|" >"$TMP/final"
  cat "$TMP/final" >"$cible"
  if [ -x "$KIT/$REF/$f" ]; then chmod +x "$cible"; fi
}

maj() {
  [ $# -ge 1 ] || usage
  VERSION="$1"; DEPOT=.
  local tout=0 f n=0
  case "${2:-}" in "") ;; --tout) tout=1 ;; *) usage ;; esac
  [[ "$VERSION" =~ ^[A-Za-z0-9._-]+$ ]] || usage
  echo "[1/3] Dépôt du projet"
  [ -f .github/workflows/homelab.yml ] || { echo "à lancer à la racine du dépôt de votre projet (.github/workflows/homelab.yml introuvable)" >&2; exit 1; }
  [ -z "$(git status --porcelain -- .github 2>/dev/null)" ] || { echo "des changements non commités dans .github/ : commitez-les ou annulez-les d'abord" >&2; exit 1; }
  noms "" || { echo "projet (team: de homelab.yml) ou app (APP: de livrer.yml) introuvable" >&2; exit 1; }
  echo "[2/3] Modèle du kit $VERSION"
  TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
  if ! git clone -q "$KIT_URL" "$TMP/kit" 2>/dev/null || ! git -C "$TMP/kit" checkout -q --detach "$VERSION" 2>/dev/null; then
    echo "version $VERSION du kit introuvable ($KIT_URL)" >&2; exit 1
  fi
  KIT="$TMP/kit"
  [ -d "$KIT/$REF" ] || { echo "le kit $VERSION ne porte pas encore le modèle ($REF) : prenez une version plus récente" >&2; exit 1; }
  classer
  echo "[3/3] Fichiers"
  if [ "$tout" = 1 ]; then RETARD="$RETARD$ADAPTE"; ADAPTE=""; fi
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    ecrire "$f"; echo "mis à jour : .github/$f"; n=$((n + 1))
  done <<<"$RETARD"
  if [ -n "$ADAPTE" ]; then echo "adaptés chez vous, laissés tels quels : $(en_ligne "$ADAPTE") (--tout pour les remplacer)"; fi
  if [ "$n" = 0 ]; then echo "Chaîne de livraison déjà à jour pour le projet $TEAM (app $APP) : rien à faire."; return 0; fi
  echo "$n fichier(s) mis à jour pour le projet $TEAM (app $APP). Ensuite : git diff, puis une branche et une PR."
}

main() {
  case "${1:-}" in
    verifier) shift; verifier "$@" ;;
    maj) shift; maj "$@" ;;
    *) usage ;;
  esac
}
main "$@"
