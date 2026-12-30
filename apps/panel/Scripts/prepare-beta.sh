#!/bin/bash
# Assemble a local static site from an already notarized Panel release.
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
fail() { echo "$*" >&2; exit 1; }
[[ $# == 1 && "$1" =~ ^Panel-[0-9]+\.[0-9]+\.[0-9]+-[a-f0-9]{8}-arm64\.zip$ ]] ||
  fail "Pass the release ZIP filename from dist/panel/releases."

dist="$(cd ../../dist/panel && pwd)"
name=$1
archive="$dist/releases/$name"
[[ -f "$archive" && ! -L "$archive" && -f "$archive.sha256" ]] || fail "Missing ZIP or checksum."
hash=$(shasum -a 256 "$archive" | awk '{print $1}')
[[ "$(cat "$archive.sha256")" == "$hash  $name" ]] || fail "Release checksum mismatch."
work=$(mktemp -d "$dist/.beta.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
out="$work/site"
mkdir "$out"
ditto -x -k "$archive" "$work/unpacked"
app="$work/unpacked/Panel.app"
[[ "$(ls -A "$work/unpacked")" == Panel.app ]] || fail "Unexpected files in the ZIP."
bash Scripts/distribution.sh verify "$app"
xcrun stapler validate "$app"
spctl --assess --type execute --verbose=2 "$app"
syspolicy_check distribution "$app"
[[ "$(lipo -archs "$app/Contents/MacOS/Panel")" == arm64 ]] || fail "Expected Apple silicon."
[[ "$(plutil -extract LSMinimumSystemVersion raw "$app/Contents/Info.plist")" == 26.0 ]] ||
  fail "Review the published system requirement."
iconutil -c iconset "$app/Contents/Resources/AppIcon.icns" -o "$work/Panel.iconset"
cp "$work/Panel.iconset/icon_128x128.png" "$out/panel.png"
cp "$app/Contents/Resources/MenuBarTemplate.svg" "$out/mark.svg"
cp "$archive" "$archive.sha256" Beta/panel.css "$out/"
cp ../../apps-docs/panel-docs/public/screenshots/{hero,controls,displays,link,pulse,clean}.webp "$out/"
node Beta/guide.mjs > "$work/guide.json"
(cd "$out" && shasum -a 256 -c "$name.sha256")
python3 - "$out" "$app/Contents/Info.plist" "$name" "$hash" <<'PY'
import json, pathlib, plistlib, re, sys
from html import escape
from html.parser import HTMLParser
from urllib.parse import urlsplit

folder, plist, name, digest = sys.argv[1:]
dest = pathlib.Path(folder)
info = plistlib.loads(pathlib.Path(plist).read_bytes())
version, build = info["CFBundleShortVersionString"], info["CFBundleVersion"]
if not name.startswith(f"Panel-{version}-") or not re.fullmatch(r"[1-9][0-9]*", build):
    sys.exit("App metadata and package name disagree.")
# The docs home and static beta site share one pinned GitHub release.
release = json.loads(pathlib.Path("../../apps-docs/panel-docs/src/config/beta.json").read_text())
base = "https://github.com/vezham-labs/vx-menubar/releases"
tag = release["notes"].removeprefix(f"{base}/tag/")
if (release["notes"] != f"{base}/tag/{tag}"
        or not re.fullmatch(rf"panel/{re.escape(version)}-beta\.[1-9][0-9]*", tag)):
    sys.exit("Expected a Panel beta release matching the app version.")
if (release["download"] != f"{base}/download/{tag}/{name}"
        or release["checksum"] != f"{base}/download/{tag}/SHA256SUMS.txt"
        or release["sha256"] != digest):
    sys.exit("The published beta links or digest do not match the verified archive.")
tokens = {"BETA": tag.rsplit(".", 1)[1], "DOWNLOAD": release["download"],
          "CHECKSUM": release["checksum"], "NOTES": release["notes"],
          "HASH": digest, "ZIP": name, "VERSION": version, "BUILD": build,
          "SIZE": f"{(dest / name).stat().st_size / 1e6:.1f} MB"}
guides = json.loads((dest.parent / "guide.json").read_text())
chapters, sections = [], []
for guide in guides:
    slug, title = guide["slug"], escape(guide["title"])
    chapters.append(f'<a href="#{slug}">{title}</a>')
    body = guide["body"].replace("<h2>", "<h3>").replace("</h2>", "</h3>")
    sections.append(f'<section><h2 id="{slug}">{title}</h2>{body}</section>')
tokens.update(CHAPTERS="".join(chapters), GUIDES="".join(sections))
pages = {"index.html": "Overview", "install.html": "Installation",
         "guide.html": "User guide", "privacy.html": "Privacy"}
layout = pathlib.Path("Beta/layout.html").read_text()
for page, label in pages.items():
    links = []
    for href, name in pages.items():
        current = ' aria-current="page"' if href == page else ""
        links.append(f'<a href="{href}"{current}>{name}</a>')
    content = (pathlib.Path("Beta") / page).read_text()
    html = layout.replace("@@CONTENT@@", content).replace("@@NAV@@", "".join(links))
    html = html.replace("@@TITLE@@", "Mac controls in your menu bar" if page == "index.html" else label)
    for key, value in tokens.items():
        html = html.replace("@@" + key + "@@", value)
    if "@@" in html:
        sys.exit(f"Unknown token in {page}")
    (dest / page).write_text(html)

release_links = {release["download"], release["notes"], release["checksum"]}

class CheckLinks(HTMLParser):
    def handle_starttag(self, tag, attrs):
        for key, ref in attrs:
            if key not in ("href", "src", "srcset"):
                continue
            link = urlsplit(ref)
            if tag == "a" and key == "href" and ref in {
                "mailto:developers@vezham.com?subject=Panel%20support",
                "mailto:developers@vezham.com?subject=Panel%20beta%20feedback",
                "mailto:developers@vezham.com?subject=Panel%20privacy",
            }:
                continue
            if key == "href" and link.path.endswith((".zip", ".sha256", "/SHA256SUMS.txt")) and ref not in release_links:
                sys.exit(f"Unexpected download in {self.current}: {ref}")
            if link.scheme == "https" and tag == "a":
                if ref.startswith(base + "/") and ref not in release_links:
                    sys.exit(f"Stale release link in {self.current}: {ref}")
                self.links.add(ref)
                continue
            target = dest / (link.path or self.current)
            if link.scheme or link.netloc or target.parent != dest or not target.is_file():
                sys.exit(f"Invalid reference in {self.current} to {ref}")
            if link.fragment and f'id="{link.fragment}"' not in target.read_text():
                sys.exit(f"Missing section in {ref}")
for page in dest.glob("*.html"):
    parser = CheckLinks()
    parser.links = set()
    parser.current = page.name
    parser.feed(page.read_text())
    parser.close()
    if release["download"] not in parser.links:
        sys.exit(f"Missing GitHub download in {page.name}")
    if page.name == "guide.html" and not release_links.issubset(parser.links):
        sys.exit("Check the GitHub release links in the Get Started guide.")
    if page.name == "install.html" and release["checksum"] not in parser.links:
        sys.exit("Missing GitHub checksum on the installation page.")
PY

target="$dist/beta/$(basename "$name" .zip)"
mkdir -p "$dist/beta"
if [[ -e "$target" ]]; then
  diff -qr "$target" "$out" || fail "Use an empty destination before replacing a previous site."
else
  mv "$out" "$target"
fi
echo "Local beta page at $target/index.html"
