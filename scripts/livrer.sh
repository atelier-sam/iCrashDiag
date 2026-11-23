#!/usr/bin/env bash
# ═══════════════════════════════════════════════════════════════════════════════════════
# livrer.sh — LA SEULE voie de `main` à une version livrée d'iCrashDiag (2026-11-23).
# Porté de la chaîne d'agent-platform (`scripts/livrer.sh`) pour une app macOS : pas de
# serveur à déployer, mais une app à construire, signer, installer et PROUVER.
#
# CE QU'UNE LIVRAISON EST, DANS L'ORDRE, ET POURQUOI CET ORDRE
#   0. préconditions : sur `main`, arbre propre, hooks actifs (`core.hooksPath infra/hooks`),
#      outils présents, contrôle du validateur de commit vert, `origin/main` ANCÊTRE de HEAD
#      (des commits locaux non publiés sont permis : le push atomique les publie avec le tag) ;
#   1. version CALCULÉE (`git-cliff --bumped-version`) — rien n'est choisi à la main ;
#   2. commit de livraison fabriqué dans un WORKTREE détaché sur HEAD : Info.plist (version +
#      numéro de build), ChangelogGenere.swift (fenêtre « Nouveautés ») et CHANGELOG.md, tous
#      générés des trailers par `scripts/generer-changelog.sh` ;
#   3. portes sur CE commit (un sha, donc un instantané figé — pas l'arbre qui bouge) :
#      swift build, swift test (dont ChangelogTests : la version a ses notes ; KnowledgeBaseTests :
#      le miroir `knowledge/` est identique), make-app.sh release (signature vérifiée,
#      check-app-bundle), version et révision lues DANS l'app construite ;
#   4. `main` avancé en avance rapide sur ce commit, tag annoté ; archive .zip + sha256 + notes ;
#   5. push ATOMIQUE de l'empreinte et du tag (`--atomic`) ; refusé → le script défait le tag
#      et ramène `main` sur l'empreinte d'AVANT (jamais `origin/main` : ça effacerait des
#      commits locaux non publiés) ;
#   6. Release sur la forge d'`origin` avec l'archive (Gitea par l'API, `curl -n` ; GitHub par
#      `gh` tant qu'`origin` y est) — best-effort : jaune, jamais rouge, la commande de reprise
#      est imprimée ;
#   7. installation dans /Applications (l'app en cours est quittée proprement) ;
#   8. PREUVE : l'app INSTALLÉE dit la version livrée et la révision du tag, sa signature tient,
#      check-app-bundle passe ; puis `livraison.json` (HORS de l'app : une référence embarquée se
#      comparerait à elle-même) — c'est ce que relit `--verifier`.
#
# ⚠️ POURQUOI `main` EST PROTÉGÉ AUSSI POUR LA BASE : les apps installées téléchargent
# `knowledge/` depuis `main` (KnowledgeBaseManager). Pousser `main` publie des motifs de
# diagnostic chez tous les utilisateurs. Les portes de l'étape 3 couvrent la base.
#
# EMPLOI
#   scripts/livrer.sh                 # tout
#   scripts/livrer.sh --essai         # étapes 0-3 dans un worktree jetable ; rien n'est écrit
#   scripts/livrer.sh --sans-publier  # étapes 0-4, 7, 8 : livré et installé ici, rien poussé
#   scripts/livrer.sh --publier       # HEAD porte DÉJÀ un tag de version local : étapes 5-6
#   scripts/livrer.sh --verifier      # étape 8 seule : l'app installée = livraison.json = tag ?
#   ICD_LIVRAISON est posée par ce script juste avant le push : `infra/hooks/pre-push` refuse
#   toute poussée vers main / v* sans elle.
#
# LIMITES DITES : signature ad hoc (pas de Developer ID, pas de notarisation) — Gatekeeper
# demandera une ouverture manuelle sur une autre machine. Pas de garde distante : les hooks
# sont locaux ; GitHub gratuit n'offre pas de ruleset sur un dépôt privé, Gitea n'en a pas posé.
# ═══════════════════════════════════════════════════════════════════════════════════════
set -euo pipefail

racine="$(cd "$(dirname "$0")/.." && pwd)"
cd "$racine"

rouge() { printf '\033[31m✗ %s\033[0m\n' "$*" >&2; exit 1; }
vert()  { printf '\033[32m✓ %s\033[0m\n' "$*"; }
jaune() { printf '\033[33m⚠ %s\033[0m\n' "$*"; }
etape() { printf '\n\033[1;36m▶ %s\033[0m\n' "$*"; }

mode="${1:-complet}"
case "$mode" in
  complet|--essai|--sans-publier|--publier|--verifier) ;;
  *) echo "usage: $0 [--essai | --sans-publier | --publier | --verifier]" >&2; exit 2 ;;
esac

APP_INSTALLEE="${LIVRER_APP_INSTALLEE:-/Applications/iCrashDiag.app}"
SORTIES="${LIVRER_SORTIES:-$HOME/.icrashdiag/livraisons}"
JOURNAL="${LIVRER_JOURNAL:-$HOME/.icrashdiag/livraison.json}"
plist() { /usr/libexec/PlistBuddy -c "Print :$2" "$1" 2>/dev/null || true; }

# ── 8. LA PREUVE (aussi seule, par --verifier) ───────────────────────────────────────
prouver() { # $1 = tag attendu ; $2 = sha attendu
  local app="$APP_INSTALLEE" v r
  [ -d "$app" ] || rouge "preuve : $app absente"
  v=$(plist "$app/Contents/Info.plist" CFBundleShortVersionString)
  r=$(plist "$app/Contents/Info.plist" ICDGitRevision)
  [ "v$v" = "$1" ] || rouge "preuve : l'app installée dit v$v, la livraison est $1"
  [ "$r" = "$2" ] || rouge "preuve : l'app installée a été construite depuis « $r », le tag $1 est $2"
  codesign --verify --deep --strict "$app" || rouge "preuve : signature invalide sur $app"
  bash scripts/check-app-bundle.sh "$app" >/dev/null || rouge "preuve : check-app-bundle rouge sur $app"
  vert "preuve : $app = $1 ($2), signature et paquet vérifiés"
}

if [ "$mode" = "--verifier" ]; then
  [ -r "$JOURNAL" ] || rouge "aucun $JOURNAL : rien n'a été livré depuis cette machine"
  tag=$(jq -r .tag "$JOURNAL"); sha=$(jq -r .revision "$JOURNAL")
  [ "$(git rev-parse "$tag^{commit}" 2>/dev/null)" = "$sha" ] || rouge "écart : $tag ne désigne plus $sha dans le dépôt"
  prouver "$tag" "$sha"
  exit 0
fi

# ── 0. PRÉCONDITIONS ──────────────────────────────────────────────────────────────────
etape "0. préconditions"
for outil in git git-cliff jq swift codesign ditto shasum; do
  command -v "$outil" >/dev/null || rouge "outil absent : $outil"
done
[ "$(git branch --show-current)" = main ] || rouge "pas sur main"
[ "$(git config --get core.hooksPath)" = infra/hooks ] || rouge "hooks inactifs : git config core.hooksPath infra/hooks"
[ -z "$(git status --porcelain)" ] || rouge "arbre modifié ou fichiers non suivis : commiter ou ranger d'abord"
bash infra/valider-message-commit.sh --controle >/dev/null || rouge "le validateur de commit échoue à son propre contrôle"
vert "main, arbre propre, hooks actifs, validateur éprouvé"

if [ "$mode" = "--publier" ]; then
  tag=$(git describe --exact-match --tags --match 'v[0-9]*' HEAD 2>/dev/null) || rouge "--publier : HEAD ne porte aucun tag de version"
  sha=$(git rev-parse HEAD)
  avant=""
else
  if [ "$mode" != "--essai" ]; then
    git fetch --quiet origin main || rouge "fetch d'origin impossible : la divergence ne peut pas être vérifiée"
    git merge-base --is-ancestor origin/main HEAD || rouge "origin/main n'est pas ancêtre de HEAD : intégrer d'abord"
  fi

  # ── 1. VERSION ────────────────────────────────────────────────────────────────────
  etape "1. version calculée"
  dernier=$(git describe --tags --abbrev=0 --match 'v[0-9]*')
  [ "$(git rev-list --count "$dernier"..HEAD)" -gt 0 ] || rouge "rien à livrer depuis $dernier"
  tag=$(git-cliff --config cliff.toml --bumped-version)
  [[ "$tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || rouge "version illisible : « $tag » (stderr de git-cliff ci-dessus)"
  ! git rev-parse -q --verify "refs/tags/$tag" >/dev/null || rouge "le tag $tag existe déjà"
  version="${tag#v}"
  build=$(( $(plist iCrashDiag/Resources/Info.plist CFBundleVersion) + 1 ))
  vert "$dernier → $tag (build $build)"

  # ── 2. COMMIT DE LIVRAISON, DANS UN WORKTREE ──────────────────────────────────────
  etape "2. commit de livraison (worktree détaché)"
  wt="$(mktemp -d "${TMPDIR:-/tmp}/icd-livraison.XXXXXX")"
  nettoyer() { git worktree remove --force "$wt" >/dev/null 2>&1 || true; }
  trap nettoyer EXIT
  git worktree add --quiet --detach "$wt" HEAD
  (
    cd "$wt"
    /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $version" -c "Set :CFBundleVersion $build" iCrashDiag/Resources/Info.plist
    bash scripts/generer-changelog.sh "$tag"
    git add iCrashDiag/Resources/Info.plist iCrashDiag/Models/ChangelogGenere.swift CHANGELOG.md
    git commit --quiet -F - <<EOF
chore(release): $tag

Changelog-FR: aucune — livraison.
Co-Authored-By: scripts/livrer.sh <livraison@icrashdiag.invalid>
EOF
  ) || rouge "le commit de livraison n'a pas pu être fabriqué"
  sha=$(git -C "$wt" rev-parse HEAD)
  vert "commit de livraison $sha"
  git -C "$wt" show --stat --format='%s' HEAD | sed 's/^/    /'

  # ── 3. PORTES SUR CE COMMIT ───────────────────────────────────────────────────────
  etape "3. portes sur $sha"
  ( cd "$wt" && swift build 2>&1 | tail -3 ) || rouge "porte swift build"
  ( cd "$wt" && swift test 2>&1 | tee "$wt/.portes-tests.log" | grep -E "✘|error:|Test run with" | tail -15
    grep -q "Test run with .* passed" "$wt/.portes-tests.log" ) || rouge "porte swift test (journal : $wt/.portes-tests.log)"
  ( cd "$wt" && bash make-app.sh release >"$wt/.portes-app.log" 2>&1 ) || { tail -20 "$wt/.portes-app.log" >&2; rouge "porte make-app.sh release"; }
  [ "$(plist "$wt/iCrashDiag.app/Contents/Info.plist" CFBundleShortVersionString)" = "$version" ] || rouge "l'app construite ne dit pas $version"
  [ "$(plist "$wt/iCrashDiag.app/Contents/Info.plist" ICDGitRevision)" = "$sha" ] || rouge "l'app construite ne porte pas la révision $sha"
  vert "build, tests, app release signée et vérifiée, version et révision cuites"

  if [ "$mode" = "--essai" ]; then
    etape "essai : notes qui seraient livrées"
    ( cd "$wt" && bash scripts/generer-changelog.sh "$tag" --notes )
    vert "--essai : $tag serait livrée ; rien n'a été écrit (worktree jeté)"
    exit 0
  fi

  # ── 4. MAIN, TAG, ARCHIVE ─────────────────────────────────────────────────────────
  etape "4. main, tag, archive"
  avant=$(git rev-parse HEAD)
  git merge --quiet --ff-only "$sha" || rouge "avance rapide de main impossible"
  git tag -a "$tag" "$sha" -m "$tag"
  sortie="$SORTIES/$tag"
  mkdir -p "$sortie"
  ditto -c -k --keepParent "$wt/iCrashDiag.app" "$sortie/iCrashDiag-$version.zip"
  ( cd "$sortie" && shasum -a 256 "iCrashDiag-$version.zip" > "iCrashDiag-$version.zip.sha256" )
  bash scripts/generer-changelog.sh "$tag" --notes > "$sortie/notes.md"
  vert "main → $sha, tag $tag, archive $sortie/iCrashDiag-$version.zip"
fi

defaire() {
  [ -n "$avant" ] || return 0
  jaune "défait : tag $tag supprimé, main ramené sur $avant"
  git tag -d "$tag" >/dev/null 2>&1 || true
  git reset --quiet --keep "$avant" || true
}

# ── 5-6. PUBLICATION ──────────────────────────────────────────────────────────────────
if [ "$mode" = complet ] || [ "$mode" = "--publier" ]; then
  etape "5. push atomique"
  if ! ICD_LIVRAISON=1 git push --atomic origin "$sha:refs/heads/main" "refs/tags/$tag"; then
    defaire
    rouge "push refusé : rien n'est publié"
  fi
  vert "origin : main et $tag publiés"

  etape "6. Release"
  sortie="$SORTIES/$tag"
  url=$(git remote get-url origin)
  if [[ "$url" == *github.com* ]]; then
    gh release create "$tag" --title "$tag" --notes-file "$sortie/notes.md" "$sortie"/iCrashDiag-*.zip \
      && vert "Release GitHub $tag" \
      || jaune "Release non créée — reprise : gh release create $tag --notes-file $sortie/notes.md $sortie/iCrashDiag-*.zip"
  else
    jaune "Release Gitea : à brancher quand origin lira Gitea (tâche jumeau Gitea) — archive dans $sortie"
  fi
fi

# ── 7-8. INSTALLATION ET PREUVE ───────────────────────────────────────────────────────
if [ "$mode" != "--publier" ]; then
  etape "7. installation dans $APP_INSTALLEE"
  osascript -e "tell application id \"$(plist iCrashDiag/Resources/Info.plist CFBundleIdentifier)\" to quit" >/dev/null 2>&1 || true
  rm -rf "$APP_INSTALLEE"
  ditto "$wt/iCrashDiag.app" "$APP_INSTALLEE"
  vert "installée"

  etape "8. preuve"
  prouver "$tag" "$sha"
  mkdir -p "$(dirname "$JOURNAL")"
  jq -n --arg tag "$tag" --arg revision "$sha" --arg app "$APP_INSTALLEE" \
        --arg quand "$(date -u +%Y-%m-%dT%H:%M:%SZ)" --arg archive "$SORTIES/$tag" \
        '{tag: $tag, revision: $revision, app: $app, livree_le: $quand, archive: $archive}' > "$JOURNAL.tmp"
  mv "$JOURNAL.tmp" "$JOURNAL"
  vert "livraison.json écrit : $JOURNAL"
fi

printf '\n\033[1;32m%s livrée.\033[0m\n' "$tag"
