import CoreWLAN
import Darwin
import Foundation

@MainActor
protocol PulseAdminSession: AnyObject {
  var result: PulseAdminResult? { get }
  func renew() -> Bool
  func release()
}

enum PulseAdminResult {
  case declined, restored, retry
}

@MainActor
final class PulseWatchdog: PulseAdminSession {
  private let gate = Process()
  private let input = Pipe()
  private let request = Process()
  private let output = Pipe()

  static var radioOn: Bool {
    CWWiFiClient.shared().interfaces()?.contains { $0.powerOn() } == true
  }

  static var interfaceUp: Bool? {
    var list: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&list) == 0, let list else { return nil }
    defer { freeifaddrs(list) }
    var entry: UnsafeMutablePointer<ifaddrs>? = list
    while let current = entry {
      let row = current.pointee
      if String(cString: row.ifa_name) == "awdl0" {
        return row.ifa_flags & UInt32(IFF_UP) != 0
      }
      entry = row.ifa_next
    }
    return nil
  }

  enum Purpose { case lowLag, closedLid }

  init(_ purpose: Purpose, restoreOnly: Bool) throws {
    // No privileged starts in the public beta, even from a stale confirmation.
    guard restoreOnly else { throw CocoaError(.featureUnsupported) }
    // vx-bot/NOTE: The pipe is a lease. Its only writer lives in Panel.
    // Closing it or losing Panel ends the unprivileged gate, even during approval.
    guard fcntl(input.fileHandleForWriting.fileDescriptor, F_SETFD, FD_CLOEXEC) == 0
    else { throw POSIXError(.EBADF) }
    try PulseAdminHeartbeat.configure(
      gate, writer: input.fileHandleForWriting, restoreOnly: true)
    gate.standardInput = input
    gate.standardOutput = FileHandle.nullDevice
    gate.standardError = FileHandle.nullDevice
    try gate.run()
    let script =
      switch purpose {
      case .lowLag:
        Self.command(parent: getpid(), lease: gate.processIdentifier, restoreOnly: true)
      case .closedLid:
        PulseLidCommand.script(
          parent: getpid(), lease: gate.processIdentifier, restoreOnly: true)
      }
    request.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
    request.arguments = [
      "-e",
      """
      on run argv
        with timeout of 1000 seconds
          return do shell script (item 1 of argv) with administrator privileges
        end timeout
      end run
      """,
      script,
    ]
    request.standardInput = FileHandle.nullDevice
    guard fcntl(output.fileHandleForReading.fileDescriptor, F_SETFL, O_NONBLOCK) == 0 else {
      release()
      throw POSIXError(.EBADF)
    }
    request.standardOutput = output
    request.standardError = FileHandle.nullDevice
    request.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LC_ALL": "C"]
    do {
      try request.run()
    } catch {
      release()
      throw error
    }
  }

  func renew() -> Bool {
    gate.isRunning && PulseAdminHeartbeat.send(input.fileHandleForWriting)
  }

  func release() {
    try? input.fileHandleForWriting.close()
  }

  var result: PulseAdminResult? {
    guard !request.isRunning else { return nil }
    return Self.decodeResult(try? output.fileHandleForReading.read(upToCount: 64))
  }

  // vx-bot/NOTE: A helper can disappear after a write but before Panel's first poll.
  // Only the explicit pre-write refusal proves the setting was left alone.
  nonisolated static func decodeResult(_ data: Data?) -> PulseAdminResult {
    guard let data else { return .retry }
    switch String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) {
    case "restored": return .restored
    case "declined": return .declined
    default: return .retry
    }
  }

  // vx-bot/NOTE: Fixed privileged operations only. The two interpolations are
  // kernel-issued process IDs, never options, interface names or user text.
  nonisolated static func command(parent: pid_t, lease: pid_t, restoreOnly: Bool) -> String {
    precondition(parent > 1 && lease > 1)
    let preamble = """
      set -u
      exec 2>/dev/null
      alive() { kill -0 \(parent) && kill -0 \(lease); }
      interface_is() {
        status=$(/sbin/ifconfig awdl0) || return 1
        printf '%s\\n' "$status" | /usr/bin/awk -v want="$1" '
          $1=="awdl0:" {
            count++
            if ($2 ~ "^flags=[[:xdigit:]]+<[[:alnum:]_,]+>$")
              state=($2 ~ "[<,]UP[,>]" ? "up" : "down")
          }
          END { if (count!=1 || state!=want) exit 1 }'
      }
      restore() {
        trap '' HUP INT TERM
        for attempt in 1 2 3; do
          if interface_is up; then printf restored; return; fi
          # Explicit recovery needs a live request. EXIT must clean up even after Panel quits.
          if [ "${1-}" = explicit ] && ! alive; then printf retry; return; fi
          if /sbin/ifconfig awdl0 up && interface_is up; then
            printf 'restored'
            return
          fi
          /bin/sleep 1
        done
        printf 'retry'
      }
      alive || { printf declined; exit 0; }

      """
    if restoreOnly { return preamble + "restore explicit" }
    #if DEBUG
      // vx-bot/NOTE: A successful write can leave AWDL up. Check again after
      // the first tick in case macOS reactivated it before Panel's first poll.
      return preamble + """
        interface_is up || { printf declined; exit 0; }
        trap 'exit 0' HUP INT TERM
        alive || { printf declined; exit 0; }
        trap restore EXIT
        SECONDS=0
        /sbin/ifconfig awdl0 down || exit 0
        interface_is down || exit 0
        remaining=900
        while alive && [ "$remaining" -gt 0 ] && [ "$SECONDS" -lt 900 ]; do
          /bin/sleep 1 || break
          remaining=$((remaining - 1))
          if [ "$remaining" -eq 899 ] || [ $((remaining % 10)) -eq 0 ]; then
            interface_is down || break
          fi
        done
        """
    #else
      return "printf declined"
    #endif
  }
}
