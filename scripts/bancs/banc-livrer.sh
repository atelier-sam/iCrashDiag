#!/usr/bin/env bash
# BANC de scripts/livrer.sh, dans des dépôts FABRIQUÉS avec un origin nu fabriqué : jamais le
# vrai dépôt (un tag posé ici serait poussé par erreur un jour). `swift`, `make-app.sh`,
# `check-app-bundle.sh` et, selon le cas, `ditto`, `git-cliff` ou `git` sont des faux : le banc
# juge l'ENCHAÎNEMENT du script, pas le compilateur. Un dépôt neuf par scénario : aucun ne
# dépend de l'état laissé par un autre.
#
#     bash scripts/bancs/banc-livrer.sh
#     BANC_LIVRER=/chemin/vers/un/autre/livrer.sh bash scripts/bancs/banc-livrer.sh   # mutation
#
# Ce qu'il prouve, chaque point étant un trou relevé par une revue Codex (23/11, puis 24/11) :
#   A. la porte de tests suit le CODE DE SORTIE de `swift test`, même quand le journal contient
#      un « Test run with … passed » ; un générateur de notes qui écrit PUIS échoue arrête le
#      commit de livraison (errexit désactivé sous `|| rouge` : il faut chaîner par `&&`) ;
#   B. une archive impossible à l'étape 4 ne laisse ni tag ni main avancé ni preuve ;
#   C. `--publier` refuse un tag léger, un tag sans `portes.ok`, un `portes.ok` d'un autre sha,
#      une archive altérée, et une archive REMPLACÉE dont on a régénéré le `.sha256` (l'empreinte
#      est dans `portes.ok`) — et ne pousse alors RIEN ; avec une vraie preuve, il pousse ;
#   D. la chaîne réelle : `--sans-publier` (tag + installation + preuve, rien poussé) PUIS
#      `--publier` (pousse ce tag-là) ;
#   E. un push REFUSÉ par l'origin (pre-receive) : rien publié, tag et main défaits ;
#   F. un push qui PUBLIE puis sort en 1 : l'origin relu dit « publié », rien n'est défait, la
#      livraison continue jusqu'à la preuve ;
#   G. un push en échec avec un origin ILLISIBLE : rien défait, la reprise est imprimée, et
#      `--publier` la mène au bout une fois l'origin revenu.
# Chaque refus a son contrôle positif : le même chemin, la pièce fautive retirée, passe.
# Non couvert : le `defaire` qui laisse un tag ÉTRANGER de même nom (fenêtre entre `avant=` et
# `git tag`, déjà fermée par le contrôle « le tag existe déjà » de l'étape 1).
set -euo pipefail
# Lancé depuis un hook, le banc hériterait de GIT_DIR et commiterait dans la vraie branche.
unset $(git rev-parse --local-env-vars) 2>/dev/null || true

source_dir="$(cd "$(dirname "$0")/../.." && pwd)"
script_juge="${BANC_LIVRER:-$source_dir/scripts/livrer.sh}"
d="$(mktemp -d "${TMPDIR:-/tmp}/icd-banc-livrer.XXXXXX")"
trap 'rm -rf "$d"' EXIT
echec=0
ok() { echo "✓ $*"; }
ko() { echo "✗ $*" >&2; echec=1; }
VRAI_GIT="$(command -v git)"
export VRAI_GIT

# ── Les faux ────────────────────────────────────────────────────────────────────────────
mkdir -p "$d/bin" "$d/bin-ditto-ko" "$d/bin-cliff-ko" "$d/bin-pousse-ko" "$d/bin-distant-muet"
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
cat > "$d/bin-cliff-ko/git-cliff" <<'EOF'
#!/usr/bin/env bash
# Faux git-cliff : l'écriture de CHANGELOG.md (--output) a LIEU, puis sort en 1 — un générateur
# qui laisse ses fichiers et échoue. Le reste passe au vrai.
vrai=$(PATH="${PATH#*:}" command -v git-cliff)
"$vrai" "$@"
for a in "$@"; do [ "$a" = --output ] && { echo "git-cliff: erreur simulée après écriture" >&2; exit 1; }; done
exit 0
EOF
cat > "$d/bin-pousse-ko/git" <<'EOF'
#!/usr/bin/env bash
# Faux git : `push` POUSSE vraiment, puis sort en 1 (connexion tombée après l'acceptation).
if [ "${1:-}" = push ]; then "$VRAI_GIT" "$@"; echo "fatal: the remote end hung up unexpectedly" >&2; exit 1; fi
exec "$VRAI_GIT" "$@"
EOF
cat > "$d/bin-distant-muet/git" <<'EOF'
#!/usr/bin/env bash
# Faux git : l'origin devient injoignable au moment du push — `push` et `ls-remote` échouent
# sans rien toucher. Le reste (dont `fetch` de l'étape 0) passe au vrai.
case "${1:-}" in
  push)      echo "fatal: unable to access origin: Connection timed out" >&2; exit 1 ;;
  ls-remote) echo "fatal: unable to access origin: Connection timed out" >&2; exit 128 ;;
esac
exec "$VRAI_GIT" "$@"
EOF
chmod +x "$d"/bin*/*
PATH_BANC="$d/bin:$PATH"

# ── Un dépôt fabriqué par scénario ─────────────────────────────────────────────────────
# Pose : o (origin nu), r (dépôt, cwd), s (sorties de livraison), base (sha poussé).
fabriquer() { # $1 = nom du scénario
  local x="$d/$1"
  o="$x/origin.git"; r="$x/depot"; s="$x/sorties"
  mkdir -p "$x/Applications"
  git init -q --bare "$o"
  git init -q -b main "$r"
  cd "$r"
  git config user.email banc@icrashdiag.invalid
  git config user.name banc
  mkdir -p scripts infra iCrashDiag/Resources iCrashDiag/Models
  cp "$script_juge" scripts/livrer.sh
  cp "$source_dir/scripts/generer-changelog.sh" scripts/
  cp -R "$source_dir/infra/hooks" infra/
  cp "$source_dir/infra/valider-message-commit.sh" infra/
  cp "$source_dir/cliff.toml" .
  git config core.hooksPath infra/hooks               # les VRAIS hooks jugent le banc
  /usr/libexec/PlistBuddy -c "Add :CFBundleIdentifier string fr.banc.icrashdiag" \
    -c "Add :CFBundleExecutable string iCrashDiag" \
    -c "Add :CFBundleShortVersionString string 1.3.1" -c "Add :CFBundleVersion string 5" \
    iCrashDiag/Resources/Info.plist >/dev/null
  cat > make-app.sh <<'EOF'
#!/usr/bin/env bash
# Faux make-app.sh : un vrai petit paquet signé ad hoc, qui porte la version et la révision
# comme le vrai les cuit — la preuve de l'étape 8 (codesign --verify) le juge pour de bon.
set -euo pipefail
rm -rf iCrashDiag.app
mkdir -p iCrashDiag.app/Contents/MacOS
cp /usr/bin/true iCrashDiag.app/Contents/MacOS/iCrashDiag
cp iCrashDiag/Resources/Info.plist iCrashDiag.app/Contents/Info.plist
/usr/libexec/PlistBuddy -c "Add :ICDGitRevision string $(git rev-parse HEAD)" iCrashDiag.app/Contents/Info.plist
codesign --force --sign - iCrashDiag.app 2>/dev/null
EOF
  printf '#!/usr/bin/env bash\n# Faux check-app-bundle.sh : le vrai juge un paquet complet.\nexit 0\n' > scripts/check-app-bundle.sh
  printf 'iCrashDiag.app/\n.build/\n' > .gitignore
  echo "// généré par scripts/generer-changelog.sh" > iCrashDiag/Models/ChangelogGenere.swift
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
  git remote add origin "$o"
  ICD_LIVRAISON=banc git push -q origin main v1.3.1 2>/dev/null
  base=$(git rev-parse HEAD)
}

livrer() { # $1 = mode ; reste = variables d'environnement « NOM=valeur »
  local mode="$1"; shift
  env "$@" PATH="${BANC_PATH:-$PATH_BANC}" LIVRER_SORTIES="$s" \
      LIVRER_APP_INSTALLEE="$(dirname "$r")/Applications/iCrashDiag.app" \
      LIVRER_JOURNAL="$(dirname "$r")/livraison.json" \
      bash scripts/livrer.sh "$mode" >"$d/sortie.log" 2>&1
}
distant() { "$VRAI_GIT" ls-remote "$o" "$1" | awk '{print $1}'; }
local_tag() { git rev-parse -q --verify "refs/tags/$1^{commit}" 2>/dev/null || true; }
journal() { tail -"${1:-8}" "$d/sortie.log" | sed 's/^/    /' >&2; }

# ── A. Porte de tests et commit de livraison ──────────────────────────────────────────
fabriquer A
if livrer --essai BANC_CODE_TESTS=1; then
  ko "A porte de tests : un swift test sorti en 1 est passé"; journal
elif grep -q "porte swift test : code 1" "$d/sortie.log"; then
  ok "A porte de tests : swift test sorti en 1 refusé malgré son « passed »"
else
  ko "A porte de tests : refus, mais pas sur la porte attendue"; journal 5
fi
if livrer --essai BANC_CODE_TESTS=0 && grep -q "v1.4.0 serait livrée" "$d/sortie.log"; then
  ok "A contrôle positif : le même essai passe quand swift test sort en 0"
else
  ko "A contrôle positif de l'essai rouge"; journal 15
fi
if BANC_PATH="$d/bin-cliff-ko:$PATH_BANC" livrer --essai; then
  ko "A commit de livraison : un générateur sorti en 1 n'a pas arrêté la livraison"; journal
elif grep -q "commit de livraison n'a pas pu être fabriqué" "$d/sortie.log"; then
  ok "A commit de livraison : générateur qui écrit puis échoue → livraison arrêtée"
else
  ko "A commit de livraison : refus, mais pas sur le commit"; journal 5
fi

# ── B. Une archive impossible ne laisse ni tag ni main avancé ──────────────────────────
fabriquer B
if BANC_PATH="$d/bin-ditto-ko:$PATH_BANC" livrer --sans-publier; then
  ko "B étape 4 : passée avec une archive impossible"
elif ! grep -q "archive impossible" "$d/sortie.log"; then
  ko "B étape 4 : refus, mais pas sur l'archive"; journal 5
elif [ -n "$(local_tag v1.4.0)" ]; then ko "B étape 4 : le tag v1.4.0 est resté"
elif [ "$(git rev-parse HEAD)" != "$base" ]; then ko "B étape 4 : main a avancé sans archive"
elif [ -e "$s/v1.4.0/portes.ok" ]; then ko "B étape 4 : une preuve des portes a été écrite sans archive"
else ok "B étape 4 : archive impossible → ni tag, ni main avancé, ni preuve"; fi

# ── C. --publier exige la preuve des portes (tags et preuves posés à la main) ───────────
fabriquer C
publier_refuse() { # $1 = libellé ; $2 = motif attendu dans le refus
  if livrer --publier; then ko "C --publier : $1 → poussé"
  elif ! grep -q "$2" "$d/sortie.log"; then ko "C --publier : $1 → refus inattendu"; journal 3
  elif [ -n "$(distant refs/tags/v1.4.0)" ]; then ko "C --publier : $1 → le tag est parti"
  else ok "C --publier : $1 → refusé, rien poussé"; fi
}
preuve() { # $1 = sha inscrit — écrit portes.ok au format de livrer.sh
  printf '%s v1.4.0 iCrashDiag-1.4.0.zip %s banc\n' "$1" "$(shasum -a 256 "$s/v1.4.0/iCrashDiag-1.4.0.zip" | awk '{print $1}')" > "$s/v1.4.0/portes.ok"
}
git tag v1.4.0                                         # léger, comme posé à la main
publier_refuse "tag léger" "pas un tag annoté"
git tag -d v1.4.0 >/dev/null
git tag -a v1.4.0 -m v1.4.0
publier_refuse "tag annoté sans portes.ok" "aucune preuve des portes"
mkdir -p "$s/v1.4.0/app/iCrashDiag.app"
( cd "$s/v1.4.0" && /usr/bin/ditto -c -k --keepParent app/iCrashDiag.app iCrashDiag-1.4.0.zip \
    && shasum -a 256 iCrashDiag-1.4.0.zip > iCrashDiag-1.4.0.zip.sha256 )
cp "$s/v1.4.0/iCrashDiag-1.4.0.zip" "$d/C-archive-des-portes.zip"
echo "- Une fonction" > "$s/v1.4.0/notes.md"
preuve "$base"
git commit -q --allow-empty -F - <<'EOF'
chore: un commit de plus que celui des portes

Changelog-FR: aucune — banc.
Co-Authored-By: banc <banc@icrashdiag.invalid>
EOF
git tag -d v1.4.0 >/dev/null; git tag -a v1.4.0 -m v1.4.0
sha=$(git rev-parse HEAD)
publier_refuse "portes.ok d'un autre sha" "ont tourné sur"
preuve "$sha"
echo "altéré" >> "$s/v1.4.0/iCrashDiag-1.4.0.zip"
publier_refuse "archive altérée" "n'est plus celle des portes"
( cd "$s/v1.4.0" && shasum -a 256 iCrashDiag-1.4.0.zip > iCrashDiag-1.4.0.zip.sha256 )
publier_refuse "archive remplacée et .sha256 régénéré" "n'est plus celle des portes"
cp "$d/C-archive-des-portes.zip" "$s/v1.4.0/iCrashDiag-1.4.0.zip"
( cd "$s/v1.4.0" && shasum -a 256 iCrashDiag-1.4.0.zip > iCrashDiag-1.4.0.zip.sha256 )
if livrer --publier && [ "$(distant refs/heads/main)" = "$sha" ] && [ -n "$(distant refs/tags/v1.4.0)" ]; then
  ok "C contrôle positif : l'archive des portes remise → main et v1.4.0 poussés"
else
  ko "C contrôle positif de --publier : rien n'est parti avec une preuve juste"; journal
fi

# ── D. La chaîne réelle : --sans-publier puis --publier ────────────────────────────────
fabriquer D
if ! livrer --sans-publier; then
  ko "D --sans-publier : rouge"; journal 12
else
  sha=$(local_tag v1.4.0)
  if [ -z "$sha" ] || [ "$(git rev-parse HEAD)" != "$sha" ]; then ko "D --sans-publier : pas de tag v1.4.0 sur HEAD"
  elif [ -n "$(distant refs/tags/v1.4.0)" ] || [ "$(distant refs/heads/main)" != "$base" ]; then ko "D --sans-publier : quelque chose a été poussé"
  elif [ "$(jq -r .revision "$(dirname "$r")/livraison.json")" != "$sha" ]; then ko "D --sans-publier : livraison.json ne nomme pas $sha"
  else ok "D --sans-publier : tag local, app installée et prouvée, livraison.json, rien poussé"; fi
  if livrer --publier && [ "$(distant refs/heads/main)" = "$sha" ] && [ -n "$(distant refs/tags/v1.4.0)" ]; then
    ok "D --publier après --sans-publier : la preuve écrite par l'étape 4 suffit, main et v1.4.0 poussés"
  else
    ko "D --publier après --sans-publier : refusé"; journal
  fi
fi

# ── E. Push refusé par l'origin : rien publié, tout défait ─────────────────────────────
fabriquer E
printf '#!/bin/sh\necho "refusé par le banc" >&2\nexit 1\n' > "$o/hooks/pre-receive"; chmod +x "$o/hooks/pre-receive"
if livrer complet; then
  ko "E push refusé : la livraison est passée"; journal
elif ! grep -q "rien n'est publié" "$d/sortie.log"; then ko "E push refusé : refus inattendu"; journal 5
elif [ -n "$(local_tag v1.4.0)" ]; then ko "E push refusé : le tag local est resté"
elif [ "$(git rev-parse HEAD)" != "$base" ]; then ko "E push refusé : main n'est pas revenu sur $base"
elif [ -n "$(distant refs/tags/v1.4.0)" ]; then ko "E push refusé : le tag est sur l'origin"
else ok "E push refusé par l'origin → tag supprimé, main ramené, rien publié"; fi
rm -f "$o/hooks/pre-receive"
if livrer complet && [ -n "$(distant refs/tags/v1.4.0)" ]; then
  ok "E contrôle positif : origin qui accepte → livré et publié"
else
  ko "E contrôle positif : rouge avec un origin qui accepte"; journal
fi

# ── F. Push qui publie puis sort en 1 : publié, rien défait ────────────────────────────
fabriquer F
if ! BANC_PATH="$d/bin-pousse-ko:$PATH_BANC" livrer complet; then
  ko "F push publié puis sorti en 1 : la livraison a rougi"; journal
else
  sha=$(local_tag v1.4.0)
  if ! grep -q "push signalé en échec, mais origin porte déjà" "$d/sortie.log"; then ko "F : l'origin n'a pas été relu"; journal 5
  elif [ -z "$sha" ] || [ "$(distant refs/heads/main)" != "$sha" ]; then ko "F : tag local défait ou main distant faux"
  elif [ "$(jq -r .revision "$(dirname "$r")/livraison.json")" != "$sha" ]; then ko "F : la preuve n'a pas été faite"
  else ok "F push publié puis sorti en 1 → origin relu, rien défait, livré et prouvé"; fi
fi

# ── G. Origin illisible au push : rien défait, reprise par --publier ───────────────────
fabriquer G
if BANC_PATH="$d/bin-distant-muet:$PATH_BANC" livrer complet; then
  ko "G origin illisible : la livraison est passée"; journal
else
  sha=$(local_tag v1.4.0)
  if ! grep -q "GARDÉS en local" "$d/sortie.log"; then ko "G origin illisible : refus inattendu"; journal 5
  elif [ -z "$sha" ] || [ "$(git rev-parse HEAD)" != "$sha" ]; then ko "G origin illisible : tag ou main défaits alors que l'origin a pu les recevoir"
  elif [ -n "$(distant refs/tags/v1.4.0)" ]; then ko "G : le faux git a laissé passer le push"
  else ok "G origin illisible → tag et main gardés, reprise imprimée"; fi
  if livrer --publier && [ "$(distant refs/heads/main)" = "$sha" ] && [ -n "$(distant refs/tags/v1.4.0)" ]; then
    ok "G reprise : --publier mène la livraison gardée au bout"
  else
    ko "G reprise : --publier refuse la livraison gardée"; journal
  fi
fi

# ── H. Jumeau Gitea : reçoit main et le tag après l'origin ; son refus ne défait rien ───
fabriquer H
g="$(dirname "$r")/gitea.git"; git init -q --bare "$g"; git remote add gitea "$g"
jumeau() { "$VRAI_GIT" ls-remote "$g" "$1" | awk '{print $1}'; }
if ! livrer complet; then
  ko "H jumeau : la livraison a rougi"; journal
else
  sha=$(local_tag v1.4.0)
  if [ "$(jumeau refs/heads/main)" != "$sha" ] || [ -z "$(jumeau refs/tags/v1.4.0)" ]; then ko "H jumeau : gitea n'a pas main = $sha et v1.4.0"; journal 6
  elif [ "$(distant refs/heads/main)" != "$sha" ]; then ko "H jumeau : l'origin n'est pas publiée"
  else ok "H jumeau Gitea : main et v1.4.0 poussés après l'origin, même sha"; fi
fi
fabriquer H2
g="$(dirname "$r")/gitea.git"; git init -q --bare "$g"; git remote add gitea "$g"
printf '#!/bin/sh\necho "gitea refuse (banc)" >&2\nexit 1\n' > "$g/hooks/pre-receive"; chmod +x "$g/hooks/pre-receive"
if ! livrer complet; then
  ko "H2 jumeau refusé : la livraison a rougi alors que l'origin est publiée"; journal
else
  sha=$(local_tag v1.4.0)
  if ! grep -q "jumeau Gitea en retard" "$d/sortie.log"; then ko "H2 : le retard du jumeau n'est pas dit"; journal 5
  elif [ -z "$sha" ] || [ "$(distant refs/heads/main)" != "$sha" ]; then ko "H2 : l'origin a été défaite"
  elif [ "$(jq -r .revision "$(dirname "$r")/livraison.json")" != "$sha" ]; then ko "H2 : la livraison n'a pas été menée au bout"
  else ok "H2 jumeau refusé → dit, avec la reprise ; origin publiée, rien défait, livré et prouvé"; fi
fi

[ "$echec" = 0 ] && echo "banc-livrer : vert" || { echo "banc-livrer : ROUGE" >&2; exit 1; }
