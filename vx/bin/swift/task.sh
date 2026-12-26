#!/bin/bash
set -euo pipefail
task=$1
if [[ "$(uname -s)" != Darwin ]]; then
  echo "Skipping $task for ${PWD##*/} (requires macOS)."
  [[ "$task" != format ]]
  exit
fi

workspace="$(cd "$(dirname "$0")/../../.." && pwd)"
scratch="$workspace/dist/${PWD##*/}/swift"
sources=(Package.swift Tests)
if [[ -d Mac/Sources ]]; then
  sources+=(Mac/Sources Scripts)
else
  sources+=(Sources)
fi

case "$task" in
  lint) exec xcrun swift-format lint -r --strict "${sources[@]}" ;;
  format) exec xcrun swift-format format -r -i "${sources[@]}" ;;
  typecheck) exec swift build --scratch-path "$scratch" --jobs 4 ;;
  test)
    shift
    exec swift test --scratch-path "$scratch" --jobs 4 "$@"
    ;;
  build) exec swift build --scratch-path "$scratch" --jobs 4 -c release ;;
  *) echo "Unknown Swift task $task" >&2; exit 1 ;;
esac
