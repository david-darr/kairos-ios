#!/bin/bash
# notarize.sh <file> <label>: sends a zip, DMG or pkg to Apple's notary service and waits for the answer.
# Used by the Mac Release workflow. Needs NOTARY_KEY (the App Store Connect API key file), ASC_KEY_ID and
# ASC_ISSUER_ID. Prints the submission id and status only; on a refusal, the problems Apple lists (the
# workflow masks the team id and the certificate holder's name). Records "<status> (<id>)" as NOTARY_<LABEL>
# in GITHUB_ENV for the run's report.
set -euo pipefail
FILE=$1
LABEL=$2
OUT="$RUNNER_TEMP/notary-$LABEL.json"

xcrun notarytool submit "$FILE" \
  --key "$NOTARY_KEY" --key-id "$ASC_KEY_ID" --issuer "$ASC_ISSUER_ID" \
  --wait --timeout 60m --output-format json > "$OUT" 2> "$RUNNER_TEMP/notary-$LABEL.err" || true

read -r ID STATUS < <(python3 - "$OUT" <<'PY'
import json, sys
try:
    data = json.load(open(sys.argv[1]))
except Exception:
    data = {}
print(data.get("id", "none"), data.get("status", "none").replace(" ", "_"))
PY
)
echo "Notarization ($LABEL): $STATUS, submission $ID"
echo "NOTARY_$(echo "$LABEL" | tr a-z A-Z)=$STATUS ($ID)" >> "$GITHUB_ENV"

if [ "$STATUS" != "Accepted" ]; then
  echo "::error::Apple did not accept the $LABEL for notarization ($STATUS)."
  sed -E 's/[A-Za-z0-9+\/=_-]{60,}/[...]/g' "$RUNNER_TEMP/notary-$LABEL.err" | head -20 || true
  if [ "$ID" != "none" ]; then
    xcrun notarytool log "$ID" --key "$NOTARY_KEY" --key-id "$ASC_KEY_ID" --issuer "$ASC_ISSUER_ID" \
      "$RUNNER_TEMP/notary-$LABEL-log.json" > /dev/null 2>&1 || true
    python3 - "$RUNNER_TEMP/notary-$LABEL-log.json" <<'PY' || true
import json, sys
log = json.load(open(sys.argv[1]))
print("Apple says:", log.get("statusSummary", ""))
for issue in (log.get("issues") or [])[:40]:
    print(f"- {issue.get('severity')}: {issue.get('path')}: {issue.get('message')}")
PY
  fi
  exit 1
fi
