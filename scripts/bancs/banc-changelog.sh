#!/usr/bin/env bash
# BANC du générateur de notes (scripts/generer-changelog.sh) et du validateur de commit, dans un
# dépôt FABRIQUÉ — jamais le vrai : un tag posé ici serait poussé par erreur un jour.
#
#     bash scripts/bancs/banc-changelog.sh
#
# Ce qu'il prouve, chaque point étant un raté vécu le 2026-11-23 ou chez agent-platform :
#   - une classe de caractères mal échappée avait transformé chaque phrase en espaces ;
#   - un guillemet dans une phrase doit rester un littéral Swift valide ;
#   - « aucune — … » n'apparaît nulle part, et ne laisse pas de titre de section vide ;
#   - une phrase sans Changelog-EN fait ÉCHOUER la génération (pas de silence) ;
#   - Changelog-Icon remplace l'icône par défaut ; les nouveautés passent avant les correctifs.
set -euo pipefail

source_dir="$(cd "$(dirname "$0")/../.." && pwd)"
d="$(mktemp -d)"
trap 'rm -rf "$d"' EXIT
echec=0
ko() { echo "✗ $*" >&2; echec=1; }

cd "$d"
git init -q -b main
git config user.email banc@icrashdiag.invalid
git config user.name banc
git config core.hooksPath "$source_dir/infra/hooks"   # le VRAI hook juge chaque commit du banc
mkdir -p scripts iCrashDiag/Models infra
cp "$source_dir/cliff.toml" .
cp "$source_dir/scripts/generer-changelog.sh" scripts/
cp "$source_dir/infra/valider-message-commit.sh" infra/

commit() { echo "$RANDOM" > "f$RANDOM"; git add -A; git commit -q -F -; }

commit <<'EOF'
chore: base

Changelog-FR: aucune — base du banc.
Co-Authored-By: banc <banc@icrashdiag.invalid>
EOF
git tag v1.3.1
commit <<'EOF'
fix(verdict): verdict par gravité

Changelog-FR: Verdict juste — Les paniques "matérielles" ne sont plus noyées.
Changelog-EN: Fair verdict — Hardware panics are no longer drowned.
Co-Authored-By: banc <banc@icrashdiag.invalid>
EOF
commit <<'EOF'
feat(achat): écran d'achat

Changelog-FR: Écran d'achat — Tient sur tout écran.
Changelog-EN: Buy screen — Fits any screen.
Changelog-Icon: cart
Co-Authored-By: banc <banc@icrashdiag.invalid>
EOF
commit <<'EOF'
chore: outillage

Changelog-FR: aucune — outillage.
Co-Authored-By: banc <banc@icrashdiag.invalid>
EOF

# Le hook refuse une nouveauté sans anglais : le commit ne doit PAS exister.
if echo x > refuse && git add refuse && git commit -q -m "feat: x" -m "Changelog-FR: Une phrase.
Co-Authored-By: banc <banc@icrashdiag.invalid>" 2>/dev/null; then
  ko "le hook commit-msg a accepté une nouveauté sans Changelog-EN"
fi
git reset -q --hard HEAD

[ "$(git-cliff --config cliff.toml --bumped-version 2>/dev/null)" = v1.4.0 ] || ko "feat après v1.3.1 ne calcule pas v1.4.0"

bash scripts/generer-changelog.sh v1.4.0 >/dev/null 2>&1 || ko "la génération échoue sur un historique valide"
g=iCrashDiag/Models/ChangelogGenere.swift
grep -q 'ChangelogEntry(version: "1.4.0", month: "20[0-9][0-9]-[01][0-9]"' "$g" || ko "entrée 1.4.0 absente ou mois illisible"
grep -q 'en: "Fair verdict — Hardware panics are no longer drowned."' "$g" || ko "phrase anglaise altérée"
grep -q 'fr: "Verdict juste — Les paniques \\"matérielles\\" ne sont plus noyées."' "$g" || ko "guillemets mal échappés"
grep -q 'kind: .feat, icon: "cart"' "$g" || ko "Changelog-Icon ignoré"
[ "$(grep -n 'kind: .feat' "$g" | cut -d: -f1)" -lt "$(grep -n 'kind: .fix' "$g" | cut -d: -f1)" ] || ko "les nouveautés ne passent pas avant les correctifs"
! grep -q aucune "$g" CHANGELOG.md || ko "« aucune » a fuité dans les notes"
! grep -q '^### Entretien' CHANGELOG.md || ko "titre de section vide (Entretien) dans CHANGELOG.md"
swiftc -parse "$g" 2>/dev/null || ko "le Swift généré ne se parse pas"

# Un commit poussé sans anglais (urgence, hook contourné) : la génération doit refuser.
echo y > y && git add y && git -c core.hooksPath=/dev/null commit -q -m "fix: y" -m "Changelog-FR: Sans anglais.
Co-Authored-By: banc <banc@icrashdiag.invalid>"
if bash scripts/generer-changelog.sh v1.4.0 >/dev/null 2>&1; then
  ko "la génération a accepté un commit sans Changelog-EN"
fi

[ "$echec" = 0 ] && echo "✓ banc-changelog : génération, échappement, filtres, refus — tout tient"
exit "$echec"
