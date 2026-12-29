#!/bin/bash
set -euo pipefail

fail() { echo "Panel signing failed: $*" >&2; exit 1; }

signing_identity() {
  local requested="${PANEL_SIGNING_IDENTITY:-}" identities
  if [[ -n "$requested" && ! "$requested" =~ ^[0-9A-Fa-f]{40}$ ]]; then
    fail 'PANEL_SIGNING_IDENTITY must be the 40-character SHA-1 of an Apple Development identity.'
  fi

  identities=$(security find-identity -v -p codesigning | awk -v requested="$requested" '
    $3 == "\"Apple" && $4 == "Development:" && (!length(requested) || toupper($2) == toupper(requested)) { print $2 }
  ' | sort -u)
  [[ -n "$identities" ]] || fail 'No matching Apple Development identity. Check Xcode → Settings → Apple Accounts → Manage Certificates.'
  [[ "$identities" =~ ^[0-9A-Fa-f]{40}$ ]] || fail 'Multiple identities. Set PANEL_SIGNING_IDENTITY to the SHA-1 of your Apple Development certificate.'
  echo "$identities"
}

sign_panel() {
  codesign --force --timestamp=none --sign "$identity" "$1"
  codesign --verify --strict --all-architectures -R="anchor apple generic and certificate leaf[subject.OU] = \"$team\" and identifier \"$identifier\"" "$1" \
    || fail "Expected $identifier signed by Apple Development team $team."
}

check_update() {
  local before after
  before=$(codesign --display -r- "$1" 2>&1 | sed -n 's/^designated => //p')
  after=$(codesign --display -r- "$2" 2>&1 | sed -n 's/^designated => //p')
  [[ -n "$before" && "$before" == "$after" && "$after" != *cdhash* ]] \
    || fail 'The signing identity changed. The previous Panel.app has been kept. Check your certificate before replacing it.'
  codesign --verify --strict --all-architectures -R="$before" "$2"
}

task=$1
staged=$2
destination=$3
source Scripts/signing-config.sh
[[ "$(plutil -extract CFBundleIdentifier raw "$staged/Contents/Info.plist")" == "$identifier" ]] \
  || fail 'The staged bundle ID differs from vx.deploy.yaml.'
identity=$(signing_identity)
sign_panel "$staged"

if [[ "$task" == check-signing ]]; then
  for key in CFBundleName CFBundleDisplayName; do
    [[ "$(plutil -extract "$key" raw "$staged/Contents/Info.plist")" == "$productName" ]] \
      || fail "$key must match the short product name $productName."
  done
  next="$(dirname "$staged")/Next.app"
  ditto "$staged" "$next"
  previous=$(plutil -extract CFBundleVersion raw "$next/Contents/Info.plist")
  plutil -replace CFBundleVersion -string "$((previous + 1))" "$next/Contents/Info.plist"
  sign_panel "$next"
  check_update "$staged" "$next"
  check_update "$next" "$staged"
  panel_code_hash() { codesign -dvvv "$1" 2>&1 | sed -n 's/^CDHash=//p'; }
  [[ "$(panel_code_hash "$staged")" != "$(panel_code_hash "$next")" ]] || fail 'Expected different code hashes.'
  echo 'Two distinct builds satisfy each other’s designated requirements.'
  exit 0
fi

[[ "$task" == build-mac && ! -L "$destination" ]] || fail 'Invalid build destination.'
if [[ -e "$destination" ]]; then
  check_update "$destination" "$staged"
  # vx-bot/NOTE: Swap the verified bundle in one step on the same volume.
  swift -e 'import Darwin
    guard renamex_np(CommandLine.arguments[1], CommandLine.arguments[2], UInt32(RENAME_SWAP)) == 0
    else { perror("Panel bundle swap"); exit(1) }' "$staged" "$destination"
else
  mv "$staged" "$destination"
fi
echo "Built dist/Panel.app with Apple Development team $team"
