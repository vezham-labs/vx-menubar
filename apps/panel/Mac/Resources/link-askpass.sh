#!/bin/sh
# vx-bot/NOTE: ssh receives one line from Panel over an anonymous pipe only after host verification.
case "$1" in
  *[Pp]assword:|*[Pp]assword:\ ) exec /usr/bin/head -n 1 ;;
  *) exit 1 ;;
esac
