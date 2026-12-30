#!/bin/bash
# Use a fresh hosted Mac. Never reset TCC, replace an installed app or publish artifacts.
set -euo pipefail
[[ "${GITHUB_ACTIONS:-}" == true && "${RUNNER_ENVIRONMENT:-}" == github-hosted ]]
[[ "$(uname -m)" == arm64 && "$(stat -f %u /dev/console)" == "$(id -u)" ]]
if pgrep -x Panel >/dev/null || defaults read app.vezham.panel >/dev/null 2>&1; then
  echo "Panel has already run on this Mac."
  exit 1
fi
work=$(mktemp -d "$RUNNER_TEMP/panel-check.XXXXXXXX")
ditto -x -k "$1" "$work"
app="$work/Panel.app"
codesign --verify --strict --deep -R='anchor apple generic and identifier "app.vezham.panel" and certificate leaf[subject.OU] = "P9W66784XL" and certificate leaf[field.1.2.840.113635.100.6.1.13] exists' "$app"
xcrun stapler validate "$app"
spctl --assess --type execute "$app"

# Observe only the event tap owners. No input is captured or generated.
clang -x c -framework CoreGraphics -o "$work/check-taps" - <<'C'
#include <CoreGraphics/CoreGraphics.h>
#include <stdlib.h>
int main(int argc, char **argv) {
  CGEventTapInformation taps[512];
  uint32_t count = 0;
  if (argc != 2 || CGGetEventTapList(512, taps, &count) != kCGErrorSuccess || count >= 512)
    return 1;
  for (uint32_t i = 0; i < count; i++)
    if (taps[i].tappingProcess == atoi(argv[1]) && taps[i].enabled) return 2;
  return 0;
}
C

# A volatile launch preference follows restoreMediaKeys -> setMedia(true).
# The shipping app should stay open and leave the input handler off.
open -n "$app" --args -panel.mediaKeys YES
sleep 7
pid=$(pgrep -x Panel)
[[ "$pid" =~ ^[0-9]+$ ]]
trap 'kill -TERM "$pid" 2>/dev/null || true' EXIT
"$work/check-taps" "$pid"

# Require a real, non-granted decision for this process. Missing evidence fails.
# Do not print system logs or any other process's decisions.
decision=$(/usr/bin/log show --last 30s --info --style compact \
  --predicate "process == \"tccd\" AND eventMessage CONTAINS \"msgID=$pid.\"" |
  awk '/AUTHREQ_CTX:|AUTHREQ_RESULT:/ {
    id = service = value = ""
    for (i=1; i<=NF; i++) {
      gsub(/,/, "", $i)
      if ($i ~ /^msgID=/) id=substr($i,7)
      if ($i == "service=kTCCServiceAccessibility") service="AX"
      if ($i ~ /^authValue=[0-9]/) value=substr($i,11)
    }
    if (id != "" && service == "AX") ax[id]=1
    if (id in ax && value != "") print value
  }' | sort -u)
case "$decision" in
  0|1) echo "Accessibility unapproved. No active input handler." ;;
  *) echo "Could not establish a clean Accessibility decision."; exit 1 ;;
esac
kill -0 "$pid"
"$work/check-taps" "$pid"
echo "The signed beta stayed open without input access."
