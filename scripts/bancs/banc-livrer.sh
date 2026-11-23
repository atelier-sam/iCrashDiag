#!/usr/bin/env bash
# BANC de scripts/livrer.sh, dans un dépôt FABRIQUÉ avec un origin nu fabriqué : jamais le vrai
# dépôt (un tag posé ici serait poussé par erreur un jour). `swift`, `make-app.sh` et, pour un
# cas, `ditto` sont des faux : le banc juge l'ENCHAÎNEMENT du script, pas le compilateur.
#
#     bash scripts/bancs/banc-livrer.sh
#
# Ce qu'il prouve, chaque point étant un trou relevé par la revue Codex du 2026-11-23 :
#   - la porte de tests suit le CODE DE SORTIE de `swift test`, même quand le journal contient
#     un « Test run with … passed » (avant : le statut était celui d'un `grep -q` final) ;
#   - une archive impossible à l'étape 4 ne laisse ni tag ni main avancé (avant : main et tag
#     posés d'abord, archive ensuite) ;
#   - `--publier` refuse un tag léger, un tag sans `portes.ok`, un `portes.ok` d'un autre sha et
#     une archive altérée, et ne pousse alors RIEN ; avec une vraie preuve, il pousse.
# Chaque refus a son contrôle positif : le même chemin, la pièce fautive retirée, passe.
set -euo pipefail
# Lancé depuis un hook, le banc hériterait de GIT_DIR et commiterait dans la vraie branche.
unset $(git rev-parse --local-env-vars) 2>/dev/null || true

source_dir="$(cd "$(dirname "$0")/../.." && pwd)"
d="$(mktemp -d "${TMPDIR:-/tmp}/icd-banc-livrer.XXXXXX")"
trap 'rm -rf "$d"' EXIT
echec=0
ok() { echo "✓ $*"; }
ko() { echo "✗ $*" >&2; echec=1; }

# ── Les faux ────────────────────────────────────────────────────────────────────────────
mkdir -p "$d/bin" "$d/bin-ditto-ko"
cat > "$d/bin/swift" <<'EOF'
#!/usr/bin/env bash
# Faux swift : `build` réussit ; `test` imprime un résumé de RÉUSSITE et sort avec
# BANC_CODE_TESTS (0 par défaut) — exactement le cas qu'un grep sur le journal laissait passer.
case "${1:-}" in
  build) echo "Build complete! (0.01s)" ;;
  test)  echo "✔ Test run with 3 tests in 1 suite passed after 0.01 seconds."
         exit "${BANC_CODE_TESTS:-0}" ;;
  *) exit 2 ;;
esac
EOF
cat > "$d/bin-ditto-ko/ditto" <<'EOF'
#!/usr/bin/env bash
# Faux ditto : l'archive (-c) échoue comme sur un disque plein ; la copie simple passe au vrai.
[ "${1:-}" = "-c" ] && { echo "ditto: No space left on device" >&2; exit 1; }
exec /usr/bin/ditto "$@"
EOF
chmod +x "$d/bin/swift" "$d/bin-ditto-ko/ditto"
PATH_BANC="$d/bin:$PATH"

# ── Le dépôt fabriqué ──────────────────────────────────────────────────────────────────
git init -q --bare "$d/origin.git"
r="$d/depot"
git init -q -b main "$r"
cd "$r"
git config user.email banc@icrashdiag.invalid
git config user.name banc
mkdir -p scripts infra iCrashDiag/Resources iCrashDiag/Models
cp "$source_dir/scripts/livrer.sh" "$source_dir/scripts/generer-changelog.sh" scripts/
cp -R "$source_dir/infra/hooks" infra/
cp "$source_dir/infra/valider-message-commit.sh" infra/
cp "$source_dir/cliff.toml" .
git config core.hooksPath infra/hooks                 # les VRAIS hooks jugent le banc
/usr/libexec/PlistBuddy -c "Add :CFBundleIdentifier string fr.banc.icrashdiag" \
  -c "Add :CFBundleShortVersionString string 1.3.1" -c "Add :CFBundleVersion string 5" \
  iCrashDiag/Resources/Info.plist >/dev/null
cat > make-app.sh <<'EOF'
#!/usr/bin/env bash
# Faux make-app.sh : un paquet qui porte la version et la révision, comme le vrai les cuit.
set -euo pipefail
mkdir -p iCrashDiag.app/Contents
cp iCrashDiag/Resources/Info.plist iCrashDiag.app/Contents/Info.plist
/usr/libexec/PlistBuddy -c "Add :ICDGitRevision string $(git rev-parse HEAD)" iCrashDiag.app/Contents/Info.plist
EOF
printf 'iCrashDiag.app/\n.build/\n' > .gitignore
echo "// généré par scripts/generer-changelog.sh" > iCrashDiag/Models/ChangelogGenere.swift   # git ne suit pas un dossier vide
git add -A
git commit -q -F - <<'EOF'
chore: base du banc

Changelog-FR: aucune — base du banc.
Co-Authored-By: banc <banc@icrashdiag.invalid>
EOF
git tag -a v1.3.1 -m v1.3.1
echo "nouveau" > fonction.txt
git add fonction.txt
git commit -q -F - <<'EOF'
feat(banc): une fonction

Changelog-FR: Une fonction — Pour le banc.
Changelog-EN: A feature — For the bench.
Co-Authored-By: banc <banc@icrashdiag.invalid>
EOF
git remote add origin "$d/origin.git"
ICD_LIVRAISON=banc git push -q origin main 2>/dev/null
base=$(git rev-parse HEAD)

livrer() { # $1 = mode ; reste = variables d'environnement « NOM=valeur »
  local mode="$1"; shift
  env "$@" PATH="${BANC_PATH:-$PATH_BANC}" LIVRER_SORTIES="$d/sorties" \
      LIVRER_APP_INSTALLEE="$d/Applications/iCrashDiag.app" LIVRER_JOURNAL="$d/livraison.json" \
      bash scripts/livrer.sh "$mode" >"$d/sortie.log" 2>&1
}
distant() { git ls-remote "$d/origin.git" "$1" | awk '{print $1}'; }

# ── 1. La porte de tests suit le code de sortie ────────────────────────────────────────
if livrer --essai BANC_CODE_TESTS=1; then
  ko "porte de tests : un swift test sorti en 1 est passé (journal ci-dessous)"; cat "$d/sortie.log" >&2
elif grep -q "porte swift test : code 1" "$d/sortie.log"; then
  ok "porte de tests : swift test sorti en 1 refusé malgré son « passed »"
else
  ko "porte de tests : refus, mais pas sur la porte attendue"; tail -5 "$d/sortie.log" >&2
fi
if livrer --essai BANC_CODE_TESTS=0 && grep -q "v1.4.0 serait livrée" "$d/sortie.log"; then
  ok "contrôle positif : le même essai passe quand swift test sort en 0"
else
  ko "contrôle positif de l'essai rouge"; tail -15 "$d/sortie.log" >&2
fi

# ── 2. Une archive impossible ne laisse ni tag ni main avancé ──────────────────────────
if BANC_PATH="$d/bin-ditto-ko:$PATH_BANC" livrer --sans-publier; then
  ko "étape 4 : passée avec une archive impossible"
elif ! grep -q "archive impossible" "$d/sortie.log"; then
  ko "étape 4 : refus, mais pas sur l'archive"; tail -5 "$d/sortie.log" >&2
else
  if git rev-parse -q --verify refs/tags/v1.4.0 >/dev/null; then ko "étape 4 : le tag v1.4.0 est resté"
  elif [ "$(git rev-parse HEAD)" != "$base" ]; then ko "étape 4 : main a avancé sans archive"
  elif [ -e "$d/sorties/v1.4.0/portes.ok" ]; then ko "étape 4 : une preuve des portes a été écrite sans archive"
  else ok "étape 4 : archive impossible → ni tag, ni main avancé, ni preuve"; fi
fi

# ── 3. --publier exige la preuve des portes ────────────────────────────────────────────
publier_refuse() { # $1 = libellé ; $2 = motif attendu dans le refus
  if livrer --publier; then ko "--publier : $1 → poussé"
  elif ! grep -q "$2" "$d/sortie.log"; then ko "--publier : $1 → refus inattendu"; tail -3 "$d/sortie.log" >&2
  elif [ -n "$(distant refs/tags/v1.4.0)" ]; then ko "--publier : $1 → le tag est parti"
  else ok "--publier : $1 → refusé, rien poussé"; fi
}
sha=$(git rev-parse HEAD)
git tag v1.4.0                                         # léger, comme posé à la main
publier_refuse "tag léger" "pas un tag annoté"
git tag -d v1.4.0 >/dev/null
git tag -a v1.4.0 -m v1.4.0
publier_refuse "tag annoté sans portes.ok" "aucune preuve des portes"
s="$d/sorties/v1.4.0"
mkdir -p "$s/app/iCrashDiag.app"
( cd "$s" && /usr/bin/ditto -c -k --keepParent app/iCrashDiag.app iCrashDiag-1.4.0.zip \
    && shasum -a 256 iCrashDiag-1.4.0.zip > iCrashDiag-1.4.0.zip.sha256 )
echo "- Une fonction" > "$s/notes.md"
echo "$base v1.4.0 banc" > "$s/portes.ok"
git commit -q --allow-empty -F - <<'EOF'
chore: un commit de plus que celui des portes

Changelog-FR: aucune — banc.
Co-Authored-By: banc <banc@icrashdiag.invalid>
EOF
git tag -d v1.4.0 >/dev/null; git tag -a v1.4.0 -m v1.4.0
sha=$(git rev-parse HEAD)
publier_refuse "portes.ok d'un autre sha" "ont tourné sur"
echo "$sha v1.4.0 banc" > "$s/portes.ok"
echo "altéré" >> "$s/iCrashDiag-1.4.0.zip"
publier_refuse "archive altérée" "ne correspond plus à son sha256"
( cd "$s" && shasum -a 256 iCrashDiag-1.4.0.zip > iCrashDiag-1.4.0.zip.sha256 )
if livrer --publier && [ "$(distant refs/heads/main)" = "$sha" ] && [ -n "$(distant refs/tags/v1.4.0)" ]; then
  ok "contrôle positif : preuve juste → main et v1.4.0 poussés vers l'origin fabriqué"
else
  ko "contrôle positif de --publier : rien n'est parti avec une preuve juste"; tail -8 "$d/sortie.log" >&2
fi

[ "$echec" = 0 ] && echo "banc-livrer : vert" || { echo "banc-livrer : ROUGE" >&2; exit 1; }
