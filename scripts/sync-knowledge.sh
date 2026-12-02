#!/usr/bin/env bash
# Copies the bundled knowledge base (single source) to the root `knowledge/` mirror.
#
# WHY a mirror: apps already installed (≤ 1.3.x) download OTA updates from
# raw.githubusercontent.com/<owner>/iCrashDiag/main/knowledge/. SwiftPM only bundles resources
# that live inside the target, so the source of truth is iCrashDiag/Resources/knowledge and the
# root folder is a generated copy. `KnowledgeBaseTests` fails when the two differ.
#
# Usage: bash scripts/sync-knowledge.sh
set -euo pipefail

racine="$(cd "$(dirname "$0")/.." && pwd)"
source_dir="${racine}/iCrashDiag/Resources/knowledge"
miroir="${racine}/knowledge"

for fichier in version.json panic-patterns.json iphone-models.json components.json part-reference.json real-cases.json; do
    cp "${source_dir}/${fichier}" "${miroir}/${fichier}"
done
echo "knowledge/ synchronisé depuis iCrashDiag/Resources/knowledge ($(jq -r .version "${miroir}/version.json"))"
