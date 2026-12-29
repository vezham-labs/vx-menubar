import Darwin

enum PulseLidCommand {
  // vx-bot/NOTE: Only process IDs assigned by the kernel reach this script.
  // A separate process owns the deadline and restores sleep even if Panel exits.
  static func script(parent: pid_t, lease: pid_t, restoreOnly: Bool) -> String {
    precondition(parent > 1 && lease > 1)
    let common = """
      set -u
      exec 2>/dev/null
      alive() { kill -0 \(parent) && kill -0 \(lease); }
      state() {
        values=$(/usr/bin/pmset -g) || return 1
        printf '%s\\n' "$values" | /usr/bin/awk '
          $1=="SleepDisabled" { count++; valid=(NF==2 && $2 ~ /^[01]$/); flag=$2 }
          END { if (count!=1 || !valid) exit 1; print flag }'
      }
      on_ac() {
        source=$(/usr/bin/pmset -g batt) || return 1
        case "$source" in "Now drawing from 'AC Power'"*) return 0 ;; *) return 1 ;; esac
      }
      restore() {
        trap '' HUP INT TERM
        for attempt in 1 2 3; do
          if [ "$(state)" = 0 ]; then printf restored; return; fi
          # Explicit recovery needs a live request. EXIT must clean up even after Panel quits.
          if [ "${1-}" = explicit ] && ! alive; then printf retry; return; fi
          /usr/bin/pmset -a disablesleep 0 >/dev/null
          if [ "$(state)" = 0 ]; then printf restored; return; fi
          /bin/sleep 1
        done
        printf retry
      }
      alive || { printf declined; exit 0; }

      """
    if restoreOnly {
      return common + """
        case "$(state)" in
          0) printf restored ;;
          1) restore explicit ;;
          *) printf retry ;;
        esac
        """
    }
    #if DEBUG
      return common + """
        on_ac && [ "$(state)" = 0 ] && alive || { printf declined; exit 0; }
        trap 'exit 0' HUP INT TERM
        trap restore EXIT
        SECONDS=0
        /usr/bin/pmset -a disablesleep 1 >/dev/null || exit 0
        [ "$(state)" = 1 ] || exit 0
        remaining=900
        while alive && [ "$remaining" -gt 0 ] && [ "$SECONDS" -lt 900 ]; do
          if [ $((remaining % 10)) -eq 0 ]; then
            on_ac && [ "$(state)" = 1 ] || break
          fi
          /bin/sleep 1 || break
          remaining=$((remaining - 1))
        done
        """
    #else
      return "printf declined"
    #endif
  }
}
