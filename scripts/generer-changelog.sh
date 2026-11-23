#!/usr/bin/env bash
# GÉNÈRE les notes de version depuis les commits — une seule source pour trois surfaces :
#   - iCrashDiag/Models/ChangelogGenere.swift  (fenêtre « Nouveautés » + Réglages → À propos)
#   - CHANGELOG.md                              (dépôt, Release Gitea)
#   - stdout avec --notes                       (corps de la Release, version demandée seule)
#
#     bash scripts/generer-changelog.sh <vX.Y.Z>            # écrit les deux fichiers
#     bash scripts/generer-changelog.sh <vX.Y.Z> --notes    # imprime les notes de <vX.Y.Z>
#
# Le tag n'a pas besoin d'exister : git-cliff attribue les commits non livrés à <vX.Y.Z>
# (`--tag`). C'est ce que fait `livrer.sh` AVANT de poser le tag, pour que le commit de
# livraison contienne déjà ses propres notes.
#
# Seules les versions POSTÉRIEURES à v1.3.1 sont générées : avant, aucun commit ne portait de
# trailer, et leurs notes écrites à la main vivent, figées, dans ChangelogHistorique.swift.
#
# ⚠️ stderr de git-cliff n'est JAMAIS jeté : « version illisible : '' » a déjà accusé la mauvaise
# pièce (agent-platform) quand la vraie erreur était dans le stderr masqué.
set -euo pipefail

racine="$(cd "$(dirname "$0")/.." && pwd)"
tag="${1:-}"
[[ "$tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "usage: $0 <vX.Y.Z> [--notes]" >&2; exit 2; }
command -v git-cliff >/dev/null || { echo "✗ git-cliff absent : brew install git-cliff" >&2; exit 1; }
command -v jq >/dev/null || { echo "✗ jq absent" >&2; exit 1; }

cd "$racine"
contexte="$(mktemp)"
trap 'rm -f "$contexte"' EXIT
git-cliff --config cliff.toml --tag "$tag" --context > "$contexte"

# Programme jq commun : les releases générées, chacune avec ses lignes visibles.
#  - version > 1.3.1 (comparaison numérique, pas lexicale : 1.10.0 > 1.9.0) ;
#  - ligne visible = trailer Changelog-FR présent et ne commençant pas par « aucune » ;
#  - genre = type conventionnel du sujet (feat, fix, perf, sec, kb), sinon « other ».
jq_releases='
  def semver: ltrimstr("v") | split(".") | map(tonumber);
  def footer($t): [.footers[]? | select(.token == $t) | .value] | first // null;
  def kind: (.raw_message | capture("^(?<t>[a-z]+)") | .t) as $t
            | if ($t | IN("feat","fix","perf","sec","kb")) then $t else "other" end;
  [ .[] | select(.version != null) | select((.version | semver) > [1,3,1])
    | { version: (.version | ltrimstr("v")),
        month: (.timestamp | strftime("%Y-%m")),
        items: [ .commits[]
                 | { fr: footer("Changelog-FR"), en: footer("Changelog-EN"),
                     icon: footer("Changelog-Icon"), kind: kind, id: .id[0:7] }
                 | select(.fr != null and (.fr | startswith("aucune") | not)) ]
               # Nouveautés d abord, puis sécurité, correctifs, performance, base, le reste.
               | sort_by(.kind as $k | ["feat","sec","fix","perf","kb","other"] | index($k)) } ]
  | sort_by(.version | semver) | reverse'

if [ "${2:-}" = "--notes" ]; then
  jq -r --arg v "${tag#v}" "$jq_releases"' | .[] | select(.version == $v) | .items[]
        | "- \(.fr)\n  _\(.en // "")_"' "$contexte"
  exit 0
fi

# Une ligne SANS Changelog-EN ne devrait pas exister (le hook commit-msg l'exige) ; un commit
# d'avant le hook, ou poussé en urgence, ne passe pas en silence.
manquants=$(jq -r "$jq_releases"' | .[] | .items[] | select(.en == null) | .id' "$contexte")
if [ -n "$manquants" ]; then
  echo "✗ commit(s) avec Changelog-FR mais sans Changelog-EN : $manquants" >&2
  exit 1
fi

# Littéral Swift : on échappe \ et ", et on retire les caractères de contrôle.
swift_entries=$(jq -r "$jq_releases"' |
  def lit: gsub("[[:cntrl:]]"; " ") | gsub("\\\\"; "\\\\") | gsub("\""; "\\\"") | "\"" + . + "\"";
  .[] |
  "        ChangelogEntry(version: \(.version | lit), month: \(.month | lit), items: [\n"
  + ( [ .items[] | "            ChangelogItem(kind: .\(.kind)"
                   + (if .icon then ", icon: \(.icon | lit)" else "" end)
                   + ", en: \(.en | lit), fr: \(.fr | lit)),  // \(.id)" ] | join("\n") )
  + "\n        ]),\n"' "$contexte")

sortie="iCrashDiag/Models/ChangelogGenere.swift"
{
  echo "// GÉNÉRÉ par scripts/generer-changelog.sh depuis les trailers Changelog-FR / Changelog-EN."
  echo "// Ne pas éditer : la prochaine livraison (scripts/livrer.sh) l'écrase."
  echo
  echo "extension Changelog {"
  echo
  echo "    static let generated: [ChangelogEntry] = ["
  [ -n "$swift_entries" ] && printf '%s\n' "$swift_entries"
  echo "    ]"
  echo "}"
} > "$sortie.tmp"
mv "$sortie.tmp" "$sortie"

git-cliff --config cliff.toml --tag "$tag" --output CHANGELOG.md
echo "✓ $sortie et CHANGELOG.md générés pour $tag"
