#!/bin/bash
set -eu

runner="${0%/*}/mole.command"
"$runner" clean --dry-run

printf '\n%s\n' 'Mole will scan again. Results can change, especially if you allow administrator access.'
printf '%s\n' 'Cleanup permanently deletes files and can empty the Trash on this Mac.'
printf '%s' 'Type CLEAN to continue or press Return to cancel. '
if IFS= read -r reply && [[ "$reply" == CLEAN ]]; then
  exec "$runner" clean
fi
printf '%s\n' 'Cleanup cancelled.'
