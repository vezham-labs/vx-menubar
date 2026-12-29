#!/bin/bash
set -euo pipefail
task=$1
if [[ "$(uname -s)" != Darwin ]]; then
  echo 'Panel requires macOS and the Xcode toolchain.'
  case "$task" in serve) exit 1 ;; *) exit 0 ;; esac
fi

dist=../../dist
generated="$dist/panel/Mac"
scratch="$dist/panel/swift"
app="$dist/Panel.app"

case "$task" in
  generate)
    mkdir -p "$generated"
    node --input-type=module <<'JS' > "$generated/Info.json"
import {readFileSync} from 'node:fs'
import {parse} from 'yaml'
const {core} = parse(readFileSync('vx.app.yaml', 'utf8'))
const {targets: {macos}} = parse(readFileSync('vx.deploy.yaml', 'utf8'))
if (!Number.isSafeInteger(macos.release.buildNumber) || macos.release.buildNumber < 1) {
  throw new Error("Set a positive integer buildNumber in vx.deploy.yaml")
}
console.log(JSON.stringify({
  CFBundleExecutable: 'Panel', CFBundleIdentifier: macos.bundleIdentifier,
  CFBundleName: core.shortName, CFBundleDisplayName: core.shortName,
  CFBundleShortVersionString: String(core.version), CFBundleVersion: String(macos.release.buildNumber),
  CFBundlePackageType: 'APPL', LSUIElement: true,
  LSApplicationCategoryType: 'public.app-category.utilities',
  LSMinimumSystemVersion: macos.deploymentTarget, NSHighResolutionCapable: true,
  NSBonjourServices: ['_vx-panel._tcp'],
  NSLocalNetworkUsageDescription: 'Find Macs for Link and reconnect to your trusted Macs on the local network.'
}))
JS
    plutil -convert xml1 -o "$generated/Info.plist" "$generated/Info.json"
    xcrun actool --compile "$generated" --platform macosx --target-device mac \
      --minimum-deployment-target "$(plutil -extract LSMinimumSystemVersion raw "$generated/Info.plist")" \
      --app-icon AppIcon --output-partial-info-plist "$generated/IconInfo.plist" \
      --output-format human-readable-text --warnings --notices Mac/Resources/AppIcon.icon
    /usr/libexec/PlistBuddy -c "Merge $generated/IconInfo.plist" "$generated/Info.plist"
    ;;
  build-mac|check-signing)
    swift build --scratch-path "$scratch" --jobs 4 -c release --product Panel
    stage=$(mktemp -d "$dist/panel/package.XXXXXXXX")
    trap 'rm -rf -- "$stage"' EXIT
    contents="$stage/Panel.app/Contents"
    mkdir -p "$contents/MacOS" "$contents/Resources"
    install -m 755 "$scratch/release/Panel" "$contents/MacOS/Panel"
    cp "$generated/Info.plist" "$contents/"
    cp "$generated/AppIcon.icns" "$generated/Assets.car" Mac/Resources/MenuBarTemplate.svg \
      Mac/Resources/MonitorControl-License.txt "$contents/Resources/"
    install -m 755 Mac/Resources/link-askpass.sh "$contents/Resources/link-askpass.sh"
    bash Scripts/sign.sh "$task" "$stage/Panel.app" "$app"
    ;;
  serve) open "$app" ;;
  *) echo "Unknown Panel task $task" >&2; exit 1 ;;
esac
