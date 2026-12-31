#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
case "${1:-}" in
  ""|--full) ;;
  *) echo 'Usage: bash qa.sh [--full]' >&2; exit 2 ;;
esac
for script in *.sh Tests/*.sh; do bash -n "$script"; done
plutil -lint Info.plist Vendor/HaasCoreML/PrivacyInfo.xcprivacy
git diff --check
bash Tests/mcp.sh
bash Tests/editor.sh
bash smoke.sh
if [[ "${1:-}" == --full ]]; then bash test.sh; fi
