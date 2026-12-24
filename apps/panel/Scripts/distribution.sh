#!/bin/bash
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
fail() { echo "Panel distribution stopped: $*" >&2; exit 1; }

team=$(node -p 'require("yaml").parse(require("node:fs").readFileSync("vx.deploy.yaml", "utf8")).targets.macos.developmentTeam')
[[ "$team" =~ ^[A-Z0-9]{10}$ ]] || fail 'Missing development team.'
identifier=app.vezham.panel
base="anchor apple generic and identifier \"$identifier\" and certificate leaf[subject.OU] = \"$team\""
developerID="$base and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"
dist="$(cd ../../dist && pwd)"
sourceApp="$dist/Panel.app"

verify_release() {
  local app="$1" signature
  [[ -d "$app" && ! -L "$app" ]] || fail 'Missing app.'
  codesign --verify --strict --all-architectures -R="$developerID" "$app" || fail 'Expected Developer ID Application for the configured team.'
  signature=$(codesign -dvvv "$app" 2>&1)
  grep -Eq 'flags=.*\([^)]*runtime' <<<"$signature" || fail 'Hardened runtime is missing.'
  grep -Eq '^Timestamp=' <<<"$signature" || fail 'Secure timestamp is missing.'
  [[ -x "$app/Contents/Resources/link-askpass.sh" ]] || fail 'Missing signed SSH prompt helper.'
  if codesign -d --entitlements - "$app" 2>/dev/null | grep -q 'com.apple.security.get-task-allow'; then
    fail 'Unexpected debugger entitlement.'
  fi
}

finish_release() {
  local candidate="$1" stage="$2"
  verify_release "$candidate"
  if ! xcrun stapler validate "$candidate" >/dev/null 2>&1; then
    xcrun stapler staple "$candidate"
  fi
  xcrun stapler validate "$candidate"
  verify_release "$candidate"
  spctl --assess --type execute --verbose=2 "$candidate"
  syspolicy_check distribution "$candidate"
  ditto -c -k --sequesterRsrc --keepParent "$candidate" "$stage/Panel.zip"
  shasum -a 256 "$stage/Panel.zip"
}

export_accepted() {
  local stage="$1" log="$1/processing.log" attempt
  for ((attempt=1; attempt<=60; attempt++)); do
    if LC_ALL=C xcodebuild -exportNotarizedApp -archivePath "$stage/Panel.xcarchive" -exportPath "$stage/accepted" > "$log" 2>&1; then
      finish_release "$stage/accepted/Panel.app" "$stage"
      return
    fi
    if ! grep -Fq 'is processing and not ready for distribution' "$log"; then
      cat "$log" >&2
      fail 'Notarization export failed. Check the existing submission in Xcode.'
    fi
    echo "Waiting for the existing submission ($attempt/60)"
    sleep 20
  done
  fail "Still processing. Resume with bash Scripts/distribution.sh resume $(basename "$stage")"
}

case "${1:-}" in
  resume)
    [[ "${2:-}" =~ ^distribution\.[a-zA-Z0-9]{8}$ ]] || fail 'Expected an existing distribution directory name.'
    stage="$dist/panel/$2"
    [[ ! -L "$stage" && -d "$stage/Panel.xcarchive" && -f "$stage/Notarize.plist" ]] || fail 'Missing notarization archive.'
    export_accepted "$stage"
    exit ;;

  verify) verify_release "${2:?Specify the signed Panel.app}"; exit ;;
  sign|notarize) ;;
  *) fail 'Choose sign, notarize, resume or verify.' ;;
esac

codesign --verify --strict --all-architectures -R="$base" "$sourceApp"
stage=$(mktemp -d "$dist/panel/distribution.XXXXXXXX")
archive="$stage/Panel.xcarchive"
app="$archive/Products/Applications/Panel.app"
mkdir -p "$(dirname "$app")"
ditto "$sourceApp" "$app"
# The development bundle and the running app must never be re-signed in place.
identity=$(codesign -dv --verbose=4 "$sourceApp" 2>&1 | sed -n 's/^Authority=\(Apple Development: .*\)/\1/p')
[[ -n "$identity" ]] || fail 'Build the development bundle first.'
codesign --force --options runtime --timestamp=none --sign "$identity" "$app"
codesign --verify --strict --all-architectures -R="$base" "$app"
python3 - "$archive" "$team" "$identity" <<'ARCHIVE'
import datetime, pathlib, plistlib, subprocess, sys
archive = pathlib.Path(sys.argv[1])
app = archive / "Products/Applications/Panel.app/Contents"
with (app / "Info.plist").open("rb") as src:
    info = plistlib.load(src)
props = {key: info[key] for key in ("CFBundleIdentifier", "CFBundleShortVersionString", "CFBundleVersion")}
props.update(ApplicationPath="Applications/Panel.app", Team=sys.argv[2], SigningIdentity=sys.argv[3],
             Architectures=subprocess.check_output(["/usr/bin/lipo", "-archs", str(app / "MacOS/Panel")], text=True).split())
with (archive / "Info.plist").open("wb") as dst:
    plistlib.dump(dict(ArchiveVersion=2, ApplicationProperties=props, Name="Panel", SchemeName="Panel",
                       CreationDate=datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None)), dst)
with (archive.parent / "ExportOptions.plist").open("wb") as dst:
    plistlib.dump(dict(method="developer-id", destination="export", signingStyle="automatic", teamID=sys.argv[2]), dst)
ARCHIVE
echo "Staged $archive"
xcodebuild -exportArchive -archivePath "$archive" -exportPath "$stage/export" \
  -exportOptionsPlist "$stage/ExportOptions.plist" -allowProvisioningUpdates
candidate="$stage/export/Panel.app"
verify_release "$candidate"
echo "Verified $candidate"
[[ "$1" == notarize ]] || exit 0

# Only this explicit target sends a verified Developer ID build to Apple.
if [[ -n "${PANEL_NOTARY_PROFILE:-}" ]]; then
  ditto -c -k --sequesterRsrc --keepParent "$candidate" "$stage/submission.zip"
  xcrun notarytool submit "$stage/submission.zip" --keychain-profile "$PANEL_NOTARY_PROFILE" \
    --wait --output-format json > "$stage/receipt.json"
  [[ "$(plutil -extract status raw "$stage/receipt.json")" == Accepted ]] || fail "Check $stage/receipt.json"
else
  # Developer ID uploads go to Apple's notary service. Never use App Store Connect distribution.
  options="$stage/Notarize.plist"
  cp "$stage/ExportOptions.plist" "$options"
  plutil -replace destination -string upload "$options"
  [[ "$(plutil -extract method raw "$options")" == developer-id ]] || fail 'Unexpected distribution method.'
  xcodebuild -exportArchive -archivePath "$archive" -exportPath "$stage/notary" \
    -exportOptionsPlist "$options" -allowProvisioningUpdates
  export_accepted "$stage"
  exit
fi
finish_release "$candidate" "$stage"
