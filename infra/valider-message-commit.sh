#!/usr/bin/env bash
# REFUSE UN MESSAGE DE COMMIT HORS FORMAT — porté d'agent-platform (`infra/valider-message-commit.sh`,
# lui-même porté de Nesos) pour iCrashDiag, le 2026-11-23.
#
#     bash infra/valider-message-commit.sh <fichier-message>
#     bash infra/valider-message-commit.sh --controle    # s'éprouve lui-même
#
# ══ CE QU'ON EXIGE, ET POURQUOI CHAQUE PIÈCE ══
#
#   1. Un SUJET typé : `type(scope)!: …`, type ∈ feat fix docs test refactor perf chore sec kb
#      merge revert build ci style. La VERSION en dépend (git-cliff : feat → mineure, fix/perf/sec
#      → correctif, `!` → majeure).
#   2. `Changelog-FR:` — UNE phrase pour qui lit, ou `aucune — <raison>` quand rien ne change
#      pour l'utilisateur. Forme conseillée : `Titre court — une phrase de détail.`
#   3. `Changelog-EN:` — la même phrase en anglais, EXIGÉE dès que Changelog-FR n'est pas
#      `aucune`. WHY : la fenêtre « Nouveautés » de l'app est générée de ces deux trailers
#      (scripts/generer-changelog.sh) et l'app se vend surtout hors de France. Sans elle, un
#      utilisateur anglophone lirait du français, ou rien.
#   4. Une ATTRIBUTION : `Co-Authored-By:` ou `Assisted-by:`.
#   5. Facultatif : `Changelog-Icon: <SF Symbol>` — l'icône de la ligne dans « Nouveautés ». Par
#      défaut, elle se déduit du type. Un test (ChangelogTests) vérifie que le symbole existe.
#
# Pas de trailer `Kanban:` ici : iCrashDiag n'a pas de tableau. La règle d'agent-platform ne se
# recopie pas là où rien ne la porte.
#
# ══ LE PIÈGE PAYÉ TROIS FOIS PAR NESOS ══
#
# `git interpret-trailers` ne lit comme trailers que le DERNIER paragraphe. Une ligne vide avant
# le bloc final en fait deux paragraphes et la première clé est jetée EN SILENCE. Seule
# `git interpret-trailers --parse` répond à « qu'est-ce que GIT lit ? ». Les clés sont en ASCII :
# une clé accentuée fait rejeter TOUT le bloc.
#
# ══ EXEMPTÉ ══
#
# Les messages que git FABRIQUE (`Merge …`), sauf sous VALIDER_SANS_EXEMPTION=1. Le commit de
# livraison `chore(release): vX.Y.Z` n'est PAS exempté : il porte `Changelog-FR: aucune —
# livraison` et son attribution comme les autres, `scripts/livrer.sh` les écrit.
set -u
# `kb` : un changement de la base de connaissance seule (publiée aux apps installées par `main`).
TYPES='feat|fix|docs|test|refactor|perf|chore|sec|kb|merge|revert|build|ci|style'
SUJET_RX="^($TYPES)(\([^)]+\))?!?: .+"

valider() { # <fichier> → 0 si le message porte la forme
  local f="$1" sujet lus manque="" fr
  [ -r "$f" ] || { echo "✗ message illisible : $f" >&2; return 2; }
  sujet=$(grep -v '^#' "$f" | grep -m1 -v '^[[:space:]]*$')
  if [ "${VALIDER_SANS_EXEMPTION:-0}" != 1 ]; then
    case "$sujet" in
      "Merge "*) echo "✓ message fabriqué par git ($sujet) — exempté"; return 0 ;;
    esac
  fi
  if ! printf '%s' "$sujet" | grep -Eq "$SUJET_RX"; then
    echo "✗ REFUSÉ — sujet sans type conventionnel : « $sujet »" >&2
    echo "  → forme : type(scope): phrase — type ∈ ${TYPES//|/ } ; \`!\` avant \`:\` = rupture" >&2
    return 1
  fi
  lus=$(grep -v '^#' "$f" | git interpret-trailers --parse)
  fr=$(sed -n 's/^Changelog-FR: *//p' <<<"$lus" | head -1)
  [ -n "$fr" ] || manque="$manque Changelog-FR"
  if [ -n "$fr" ] && [[ "$fr" != aucune* ]] && ! grep -Eq '^Changelog-EN: *[^ ]' <<<"$lus"; then
    manque="$manque Changelog-EN"
  fi
  grep -Eq '^(Co-Authored-By|Assisted-by):' <<<"$lus" || manque="$manque Co-Authored-By|Assisted-by"
  if [ -n "$manque" ]; then
    echo "✗ REFUSÉ — git ne lit pas :$manque" >&2
    echo "  ce que git lit vraiment :" >&2
    if [ -n "$lus" ]; then sed 's/^/    /' <<<"$lus" >&2; else echo "    (aucun trailer)" >&2; fi
    echo "  → les trailers en FIN de message, SANS ligne vide entre eux :" >&2
    echo "      Changelog-FR: <Titre — détail>   (ou : aucune — raison)" >&2
    echo "      Changelog-EN: <Title — detail>   (exigé sauf si Changelog-FR vaut « aucune »)" >&2
    echo "      Co-Authored-By: Nom <mail>       (ou Assisted-by: <modèle>)" >&2
    return 1
  fi
  echo "✓ sujet typé, Changelog-FR/EN et attribution lus par git"
}

# ══ LE CONTRÔLE : les ratés réels, et la forme correcte ══
# Un validateur qui rend « ✓ » sur tout est pire que pas de validateur, puisqu'on le croit.
controle() {
  local d ok=0
  d=$(mktemp -d)
  printf 'feat(x): titre\n\ncorps\n\nChangelog-FR: aucune — x.\n' > "$d/sans-attribution"
  printf 'feat(x): titre\n\ncorps\n\nChangelog-FR: aucune — x.\n\nCo-Authored-By: X <x@y>\n' > "$d/ligne-vide"
  printf 'titre sans type\n\nChangelog-FR: aucune — x.\nCo-Authored-By: X <x@y>\n' > "$d/sans-type"
  printf 'feat(x): titre\n\ncorps sans aucun trailer\n' > "$d/rien"
  printf 'feat(x): titre\n\nNouveauté: accent.\nCo-Authored-By: X <x@y>\n' > "$d/accent"
  printf 'Revert "feat(x): y"\n\nThis reverts commit abc.\n' > "$d/revert-nu"
  printf 'feat(x): titre\n\nChangelog-FR: Verdict juste — détail.\nCo-Authored-By: X <x@y>\n' > "$d/sans-anglais"
  printf 'feat(x): titre\n\nChangelog-FR: Verdict juste — détail.\nChangelog-EN:\nCo-Authored-By: X <x@y>\n' > "$d/anglais-vide"
  printf 'feat(x): titre\n\nChangelog-FR: Verdict juste — détail.\nChangelog-EN: Fair verdict — detail.\nCo-Authored-By: X <x@y>\n' > "$d/correct"
  printf 'chore(x): titre\n\nChangelog-FR: aucune — outillage.\nCo-Authored-By: X <x@y>\n' > "$d/correct-aucune"
  printf 'fix: titre\n\nChangelog-FR: Le bouton marche.\nChangelog-EN: The button works.\nChangelog-Icon: hammer\nAssisted-by: claude-opus-5-5\n' > "$d/correct-agent"
  printf 'chore(release): v1.4.0\n\nChangelog-FR: aucune — livraison.\nCo-Authored-By: scripts/livrer.sh <noreply@atelier-sam.fr>\n' > "$d/livraison"
  printf 'Merge branch '"'"'x'"'"' into main\n' > "$d/merge-git"
  valider "$d/sans-attribution" >/dev/null 2>&1 && { echo "✗ le raté « attribution absente » est passé" >&2; ok=1; }
  valider "$d/ligne-vide"       >/dev/null 2>&1 && { echo "✗ le raté « ligne vide » est passé" >&2; ok=1; }
  valider "$d/sans-type"        >/dev/null 2>&1 && { echo "✗ le raté « sujet sans type » est passé" >&2; ok=1; }
  valider "$d/rien"             >/dev/null 2>&1 && { echo "✗ un message SANS trailer est passé" >&2; ok=1; }
  valider "$d/accent"           >/dev/null 2>&1 && { echo "✗ le raté « clé accentuée » est passé" >&2; ok=1; }
  valider "$d/revert-nu"        >/dev/null 2>&1 && { echo "✗ un revert SANS trailer est passé" >&2; ok=1; }
  valider "$d/sans-anglais"     >/dev/null 2>&1 && { echo "✗ une nouveauté SANS Changelog-EN est passée" >&2; ok=1; }
  valider "$d/anglais-vide"     >/dev/null 2>&1 && { echo "✗ un Changelog-EN VIDE est passé" >&2; ok=1; }
  VALIDER_SANS_EXEMPTION=1 valider "$d/merge-git" >/dev/null 2>&1 && { echo "✗ l exemption Merge a survécu à VALIDER_SANS_EXEMPTION=1" >&2; ok=1; }
  valider "$d/correct"          >/dev/null 2>&1 || { echo "✗ la forme CORRECTE est refusée — le validateur refuse tout" >&2; ok=1; }
  valider "$d/correct-aucune"   >/dev/null 2>&1 || { echo "✗ un commit « aucune » est refusé faute d anglais" >&2; ok=1; }
  valider "$d/correct-agent"    >/dev/null 2>&1 || { echo "✗ la forme AGENT (Assisted-by + icône) est refusée" >&2; ok=1; }
  valider "$d/livraison"        >/dev/null 2>&1 || { echo "✗ le commit de LIVRAISON est refusé — livrer.sh ne peut plus livrer" >&2; ok=1; }
  valider "$d/merge-git"        >/dev/null 2>&1 || { echo "✗ un message de fusion fabriqué par git est refusé" >&2; ok=1; }
  rm -rf "$d"
  [ "$ok" = 0 ] && echo "✓ contrôle : les neuf ratés sont refusés, les cinq formes correctes passent"
  return "$ok"
}

case "${1:-}" in
  --controle) controle ;;
  "") echo "usage: $0 <fichier-message> | --controle" >&2; exit 2 ;;
  *) valider "$1" ;;
esac
