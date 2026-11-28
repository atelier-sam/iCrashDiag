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
#   4. archive .zip + sha256 + notes + `portes.ok` (le sha dont les portes sont passées) écrits
#      et vérifiés D'ABORD, puis seulement `main` avancé en avance rapide et tag annoté : un
#      disque plein ne laisse jamais un tag sans archive. Tout échec entre ces références et la
#      fin (push confirmé, ou preuve de l'installation en --sans-publier) les défait ;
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
#   scripts/livrer.sh --publier       # HEAD porte DÉJÀ un tag de version local : étapes 5-6,
#                                     # seulement si `portes.ok` de CE tag nomme HEAD et que
#                                     # l'archive se vérifie (un tag posé à la main ne passe pas)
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

# `avant` : l'empreinte de main AVANT que l'étape 4 pose ses références (vide tant qu'elles ne
# sont pas posées). `acquis` : 1 une fois la livraison hors d'atteinte d'un défaire (push
# confirmé, ou preuve de l'installation en --sans-publier). Lus par le piège de sortie.
avant=""
acquis=0
wt=""

# Défini AVANT l'étape 4 : le piège de sortie l'appelle dès qu'elle a posé ses références.
# Revient sur l'empreinte d'AVANT, jamais sur origin/main (des commits locaux non publiés
# sont permis et seraient effacés).
# Ne défait QUE ce que cette livraison a posé : le tag seulement s'il désigne `$sha`, main
# seulement si HEAD est `$sha`. WHY (re-revue Codex du 2026-11-24) : appelé par le piège de
# sortie entre `avant=` et la pose du tag, l'ancien `defaire` supprimait un tag de même nom
# qu'il n'avait pas posé, et reculait main même quand l'avance rapide n'avait pas eu lieu.
defaire() {
  [ -n "$avant" ] || return 0
  if [ "$(git rev-parse -q --verify "refs/tags/$tag^{commit}" 2>/dev/null)" = "$sha" ]; then
    git tag -d "$tag" >/dev/null 2>&1 || true
    jaune "défait : tag $tag supprimé"
  elif git rev-parse -q --verify "refs/tags/$tag" >/dev/null 2>&1; then
    jaune "défait : tag $tag LAISSÉ (il ne désigne pas $sha, ce n'est pas le nôtre)"
  fi
  if [ "$(git rev-parse HEAD)" = "$sha" ]; then
    git reset --quiet --keep "$avant" || jaune "main n'a pas pu revenir sur $avant : git reset --keep $avant"
    jaune "défait : main ramené sur $avant"
  fi
  avant=""                                         # idempotent : le piège de sortie repasse ici
}

# Un push en échec ne veut PAS dire « rien n'est publié » : la connexion peut tomber après que
# le distant a accepté. Défaire alors effacerait en local un tag déjà public, et la relance
# recalculerait une autre version. On LIT donc le distant avant de décider (re-revue Codex du
# 2026-11-24) :
#   - main = $sha ET tag = le nôtre  → publié : on continue (jaune) ;
#   - ni l'un ni l'autre             → rien publié : on défait ;
#   - distant illisible, ou partiel  → on ne défait RIEN et on imprime la reprise (--publier).
pousser() {
  etape "5. push atomique"
  if ICD_LIVRAISON=1 git push --atomic origin "$sha:refs/heads/main" "refs/tags/$tag"; then
    acquis=1
    vert "origin : main et $tag publiés"
    return 0
  fi
  local lu main_d tag_d tag_l
  tag_l=$(git rev-parse "refs/tags/$tag")
  if ! lu=$(git ls-remote origin refs/heads/main "refs/tags/$tag"); then
    acquis=1                                       # indéterminé : surtout ne rien défaire
    rouge "push en échec et origin illisible : main et $tag GARDÉS en local ($sha). Reprise, une fois origin joignable : bash scripts/livrer.sh --publier"
  fi
  main_d=$(awk '$2 == "refs/heads/main" {print $1}' <<<"$lu")
  tag_d=$(awk -v r="refs/tags/$tag" '$2 == r {print $1}' <<<"$lu")
  if [ "$main_d" = "$sha" ] && [ "$tag_d" = "$tag_l" ]; then
    acquis=1
    jaune "push signalé en échec, mais origin porte déjà main = $sha et $tag : publié"
    return 0
  fi
  if [ -z "$tag_d" ] && [ "$main_d" != "$sha" ]; then
    defaire
    rouge "push refusé : rien n'est publié (origin relu : ni main = $sha, ni $tag)"
  fi
  acquis=1
  rouge "push en échec, origin PARTIEL (main = ${main_d:-absent}, $tag = ${tag_d:-absent}) : rien défait ; à regarder, puis bash scripts/livrer.sh --publier"
}

# Ce qui prouve, à --publier, que les portes ont tourné sur le sha du tag : écrit par l'étape 4
# APRÈS les portes, relu ici. Garde contre l'erreur (un tag posé à la main), pas contre un
# faussaire : le fichier est local et lisible.
# Format (une ligne) : `<sha> <tag> <archive> <sha256 de l'archive> <date>`. WHY de l'empreinte
# DANS portes.ok (re-revue Codex du 2026-11-24) : le seul `.sha256` voisin se régénère d'un
# geste, et une archive remplacée puis « re-hachée » passait ; l'empreinte écrite au moment
# des portes lie l'archive au sha qui les a passées.
# Le jumeau Gitea (forge de Sam, tâche #5, 2026-11-28) reçoit main et le tag APRÈS l'origin.
# WHY l'origin reste GitHub : les apps installées lisent leur base de connaissances sur `main`
# de GitHub (KnowledgeBaseManager) et les techniciens y téléchargent les Releases. WHY par ce
# script : `pre-push` refuse main et les tags à la main, vers TOUS les remotes. Un échec ici ne
# défait rien — l'origin est publiée : il se dit, avec la commande de reprise.
doubler_gitea() {
  git remote get-url gitea >/dev/null 2>&1 || return 0
  etape "5 bis. jumeau Gitea"
  local lu main_g tag_g
  ICD_LIVRAISON=1 git push --atomic gitea "$sha:refs/heads/main" "refs/tags/$tag" || true
  lu=$(git ls-remote gitea refs/heads/main "refs/tags/$tag" 2>/dev/null) || lu=""
  main_g=$(awk '$2 == "refs/heads/main" {print $1}' <<<"$lu")
  tag_g=$(awk -v r="refs/tags/$tag" '$2 == r {print $1}' <<<"$lu")
  if [ "$main_g" = "$sha" ] && [ "$tag_g" = "$(git rev-parse "refs/tags/$tag")" ]; then
    vert "gitea : main = $sha et $tag, comme l'origin"
  else
    jaune "jumeau Gitea en retard (main = ${main_g:-absent}, $tag = ${tag_g:-absent}) ; rien défait, l'origin est publiée. Reprise : ICD_LIVRAISON=1 git push --atomic gitea $sha:refs/heads/main refs/tags/$tag"
  fi
}

preuve_des_portes() { # $1 = tag ; $2 = sha attendu
  local s="$SORTIES/$1" l_sha="" l_tag="" l_zip="" l_emp="" reste="" emp
  [ -r "$s/portes.ok" ] || rouge "--publier : aucune preuve des portes pour $1 ($s/portes.ok) — livrer par --sans-publier d'abord"
  read -r l_sha l_tag l_zip l_emp reste < "$s/portes.ok" || true
  [ "$l_sha" = "$2" ] || rouge "--publier : les portes de $1 ont tourné sur « $l_sha », le tag désigne $2"
  [ "$l_tag" = "$1" ] || rouge "--publier : portes.ok est celui de « $l_tag », pas de $1"
  [ "$l_zip" = "iCrashDiag-${1#v}.zip" ] || rouge "--publier : portes.ok nomme l'archive « $l_zip », attendu iCrashDiag-${1#v}.zip"
  [ -s "$s/notes.md" ] || rouge "--publier : notes absentes ou vides ($s/notes.md)"
  [ -r "$s/$l_zip" ] || rouge "--publier : archive absente ($s/$l_zip)"
  emp=$(shasum -a 256 "$s/$l_zip" | awk '{print $1}')
  [ "$emp" = "$l_emp" ] || rouge "--publier : l'archive de $1 n'est plus celle des portes (empreinte $emp, portes.ok dit « $l_emp »)"
  ( cd "$s" && shasum -a 256 -c "$l_zip.sha256" >/dev/null ) || rouge "--publier : l'archive de $1 ne correspond plus à son sha256"
}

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
  [ "$(git cat-file -t "refs/tags/$tag")" = tag ] || rouge "--publier : $tag n'est pas un tag annoté (posé à la main ?)"
  preuve_des_portes "$tag" "$sha"
  vert "portes de $tag prouvées sur $sha, archive vérifiée"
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
  # Journaux des portes HORS du worktree : `worktree remove --force` les emporterait, et le
  # message rouge pointerait vers un fichier disparu.
  journaux="$(mktemp -d "${TMPDIR:-/tmp}/icd-portes.XXXXXX")"
  a_la_sortie() {
    # Une sortie (rouge, interruption) entre la pose des références et l'acquis les défait.
    if [ -n "$avant" ] && [ "$acquis" = 0 ]; then defaire; fi
    [ -z "$wt" ] || git worktree remove --force "$wt" >/dev/null 2>&1 || true
  }
  trap a_la_sortie EXIT
  git worktree add --quiet --detach "$wt" HEAD
  # Chaîné par `&&` : sous `|| rouge`, bash DÉSACTIVE errexit dans le sous-shell, et un
  # générateur en échec laissait commiter une livraison sans ses notes (re-revue Codex du
  # 2026-11-24 ; banc : générateur qui écrit puis sort en 1).
  (
    cd "$wt" \
      && /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $version" -c "Set :CFBundleVersion $build" iCrashDiag/Resources/Info.plist \
      && bash scripts/generer-changelog.sh "$tag" \
      && git add iCrashDiag/Resources/Info.plist iCrashDiag/Models/ChangelogGenere.swift CHANGELOG.md \
      && git commit --quiet -F - <<EOF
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
  ( cd "$wt" && swift build >"$journaux/build.log" 2>&1 ) || { tail -20 "$journaux/build.log" >&2; rouge "porte swift build (journal : $journaux/build.log)"; }
  tail -1 "$journaux/build.log"
  # Le CODE DE SORTIE de swift test décide, le résumé ne fait qu'afficher. WHY : la porte
  # était le statut d'un `grep -q` final sur le journal, et un « Test run with … passed »
  # d'une bibliothèque de tests laissait passer l'échec de l'autre (XCTest et Swift Testing
  # impriment chacun le leur). Revue Codex du 2026-11-23.
  if ( cd "$wt" && swift test >"$journaux/tests.log" 2>&1 ); then statut_tests=0; else statut_tests=$?; fi
  grep -E "✘|error:|Test run with|Executed [0-9]+ tests?" "$journaux/tests.log" | tail -15 || true
  [ "$statut_tests" -eq 0 ] || rouge "porte swift test : code $statut_tests (journal : $journaux/tests.log)"
  grep -q "Test run with .* passed" "$journaux/tests.log" || rouge "porte swift test : aucun résumé de réussite (journal : $journaux/tests.log)"
  ( cd "$wt" && bash make-app.sh release >"$journaux/app.log" 2>&1 ) || { tail -20 "$journaux/app.log" >&2; rouge "porte make-app.sh release (journal : $journaux/app.log)"; }
  [ "$(plist "$wt/iCrashDiag.app/Contents/Info.plist" CFBundleShortVersionString)" = "$version" ] || rouge "l'app construite ne dit pas $version"
  [ "$(plist "$wt/iCrashDiag.app/Contents/Info.plist" ICDGitRevision)" = "$sha" ] || rouge "l'app construite ne porte pas la révision $sha"
  vert "build, tests, app release signée et vérifiée, version et révision cuites"

  if [ "$mode" = "--essai" ]; then
    etape "essai : notes qui seraient livrées"
    ( cd "$wt" && bash scripts/generer-changelog.sh "$tag" --notes )
    vert "--essai : $tag serait livrée ; rien n'a été écrit (worktree jeté)"
    exit 0
  fi

  # ── 4. ARCHIVE, PUIS MAIN ET TAG ──────────────────────────────────────────────────
  # Les artefacts D'ABORD, vérifiés : une archive qui échoue (disque plein) ne laisse ni tag
  # ni main avancé, et la relance refait tout. Revue Codex du 2026-11-23.
  etape "4. archive, puis main et tag"
  sortie="$SORTIES/$tag"
  rm -f "$sortie/portes.ok"                       # une preuve d'une tentative précédente ne vaut rien ici
  mkdir -p "$sortie"
  ditto -c -k --keepParent "$wt/iCrashDiag.app" "$sortie/iCrashDiag-$version.zip" || rouge "archive impossible"
  ( cd "$sortie" && shasum -a 256 "iCrashDiag-$version.zip" > "iCrashDiag-$version.zip.sha256" \
      && shasum -a 256 -c "iCrashDiag-$version.zip.sha256" >/dev/null ) || rouge "sha256 de l'archive impossible ou faux"
  ( cd "$wt" && bash scripts/generer-changelog.sh "$tag" --notes ) > "$sortie/notes.md" || rouge "notes impossibles"
  [ -s "$sortie/notes.md" ] || rouge "notes vides"
  printf '%s %s %s %s %s\n' "$sha" "$tag" "iCrashDiag-$version.zip" \
    "$(awk '{print $1}' "$sortie/iCrashDiag-$version.zip.sha256")" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" > "$sortie/portes.ok"
  avant=$(git rev-parse HEAD)
  git merge --quiet --ff-only "$sha" || rouge "avance rapide de main impossible"
  git tag -a "$tag" "$sha" -m "$tag" || rouge "tag $tag impossible"
  vert "archive $sortie/iCrashDiag-$version.zip vérifiée ; main → $sha, tag $tag"
fi

# ── 5-6. PUBLICATION ──────────────────────────────────────────────────────────────────
if [ "$mode" = complet ] || [ "$mode" = "--publier" ]; then
  pousser                                          # pose acquis=1 dès que c'est publié
  doubler_gitea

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
  # Quitter SEULEMENT si l'app installée tourne : un `tell application id` vers une app que
  # Launch Services ne connaît pas peut ouvrir « Où se trouve… ? » et bloquer le script.
  if pgrep -f "$APP_INSTALLEE/Contents/MacOS/" >/dev/null 2>&1; then
    osascript -e "tell application id \"$(plist iCrashDiag/Resources/Info.plist CFBundleIdentifier)\" to quit" >/dev/null 2>&1 || true
  fi
  rm -rf "$APP_INSTALLEE"
  ditto "$wt/iCrashDiag.app" "$APP_INSTALLEE"
  vert "installée"

  etape "8. preuve"
  prouver "$tag" "$sha"
  acquis=1
  mkdir -p "$(dirname "$JOURNAL")"
  jq -n --arg tag "$tag" --arg revision "$sha" --arg app "$APP_INSTALLEE" \
        --arg quand "$(date -u +%Y-%m-%dT%H:%M:%SZ)" --arg archive "$SORTIES/$tag" \
        '{tag: $tag, revision: $revision, app: $app, livree_le: $quand, archive: $archive}' > "$JOURNAL.tmp"
  mv "$JOURNAL.tmp" "$JOURNAL"
  vert "livraison.json écrit : $JOURNAL"
fi

printf '\n\033[1;32m%s livrée.\033[0m\n' "$tag"
