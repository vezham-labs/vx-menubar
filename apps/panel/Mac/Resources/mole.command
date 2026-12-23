#!/bin/bash
set -eu

cd "$HOME"
for file in /opt/homebrew/bin/mole /usr/local/bin/mole "$HOME/.local/bin/mole"; do
  if [[ -f "$file" && -x "$file" ]]; then
    exec "$file" "$@"
  fi
done

printf '%s\n' 'Panel needs the Mole CLI on this Mac.' \
  'Install with Homebrew using brew install mole' \
  'https://github.com/tw93/Mole' >&2
exit 1
