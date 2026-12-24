# Sourced by both signing paths from the Panel app directory.
settings=$(node <<'JS'
const {readFileSync} = require('node:fs')
const {parse} = require('yaml')
const {targets: {macos}} = parse(readFileSync('vx.deploy.yaml', 'utf8'))
const {bundleIdentifier, distribution, release: {teamId, scheme, productName}} = macos
if (!/^[A-Z0-9]{10}$/.test(teamId) || !/^[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+$/.test(bundleIdentifier)) {
  throw new Error('Invalid macOS team or bundle identifier in vx.deploy.yaml')
}
if (distribution !== 'developer-id' || productName !== 'Panel' || !/^[A-Za-z0-9][A-Za-z0-9 ._-]*$/.test(scheme ?? '')) {
  throw new Error('Expected a Developer ID release for the Panel product with a valid scheme')
}
console.log([teamId, bundleIdentifier, scheme, productName].join('\t'))
JS
)
IFS=$'\t' read -r team identifier scheme productName <<< "$settings"
