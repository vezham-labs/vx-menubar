#!/bin/sh
# vx-bot/NOTE: Only the waiting password reader may signal readiness. The login
# stays in the anonymous pipes between Panel, this helper and Apple's ssh.
case "$1" in
  *[Pp]assword:|*[Pp]assword:\ ) ;;
  *) exit 1 ;;
esac
printf '\nPANEL-ASKPASS-READY\n' >&2
IFS= read -r password || exit 1
printf '%s\n' "$password" || exit 1
printf '\nPANEL-ASKPASS-SENT\n' >&2
