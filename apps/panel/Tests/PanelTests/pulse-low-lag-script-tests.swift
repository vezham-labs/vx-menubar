import Foundation
import Testing

@testable import Panel

@Suite(.serialized)
struct PulseLowLagScriptTests {
  // Exercise the helper's actual lease and exit traps. Only the shell fixture can change state.
  private static let fixture = #"""
    exec 3>&1
    up=1
    ticks=0
    checks=0
    case "$SCENARIO" in off|recover|noEffect|expiredRestore|expiredRetry) up=0 ;; esac
    lease_alive() {
      case "$SCENARIO" in
        cancelled) return 1 ;;
        revoked|expiredRestore)
          if [ "$1" = 202 ]; then checks=$((checks+1)); fi
          [ "$checks" -lt 2 ] ;;
        lease|expiredRetry) [ "$ticks" -eq 0 ] ;;
        *) return 0 ;;
      esac
    }
    clock_tick() {
      ticks=$((ticks+1))
      if [ "$ticks" -gt 905 ]; then exit 2; fi
      if [ "$SCENARIO" = stalled ]; then SECONDS=901; fi
      case "$SCENARIO" in
        ignoredPause|failedConfirmation|invalidConfirmation|reactivated)
          printf 'tick %s\n' "$ticks" >&3
          if [ "$SCENARIO" = reactivated ]; then up=1; fi
          [ "$ticks" -lt 2 ] || return 1 ;;
      esac
    }
    interface() {
      [ "$1" = awdl0 ] || exit 3
      case "${2-}" in
        down)
          printf 'down\n' >&3
          if [ "$SCENARIO" != ignoredPause ]; then up=0; fi
          if [ "$SCENARIO" = interrupted ]; then
            kill -TERM "$$"
            printf 'continued after termination\n' >&3
          fi
          [ "$SCENARIO" != partial ] ;;
        up)
          printf 'up at %s\n' "$ticks" >&3
          if [ "$SCENARIO" = interrupted ]; then kill -TERM "$$"; fi
          case "$SCENARIO" in noEffect|expiredRetry) ;; *) up=1 ;; esac ;;
        "")
          if [ "$SCENARIO" = liveRead ]; then /sbin/ifconfig awdl0; return; fi
          if [ "$up" = 0 ]; then
            case "$SCENARIO" in
              failedConfirmation) printf 'awdl0: flags=8862<BROADCAST>\n'; return 1 ;;
              invalidConfirmation) printf 'awdl0: status unavailable\n'; return 0 ;;
            esac
          fi
          if [ "$up" = 1 ]; then printf 'awdl0: flags=8863<UP,BROADCAST>\n'
          else printf 'awdl0: flags=8862<BROADCAST>\n'; fi
          [ "$SCENARIO" != failedRead ] ;;
        *) exit 4 ;;
      esac
    }
    """#

  private func run(_ scenario: String, recovery: Bool = false) throws -> [String] {
    let command = PulseWatchdog.command(parent: 101, lease: 202, restoreOnly: recovery)
      .replacingOccurrences(of: "/sbin/ifconfig", with: "interface")
      .replacingOccurrences(of: "/bin/sleep", with: "clock_tick")
      .replacingOccurrences(of: "kill -0", with: "lease_alive")
    let checked = command.replacingOccurrences(of: "/usr/bin/awk", with: "")
      .replacingOccurrences(of: "/dev/null", with: "")
    try #require(!checked.contains("/") && !checked.contains("kill") && !checked.contains("PATH="))
    try #require(!checked.contains("system(") && !checked.contains("ifconfig"))
    let job = Process()
    job.executableURL = URL(filePath: "/bin/sh")
    job.environment = ["SCENARIO": scenario, "LC_ALL": "C", "PATH": "/dev/null"]
    job.arguments = ["-c", Self.fixture + "\n" + command]
    let pipe = Pipe()
    job.standardInput = FileHandle.nullDevice
    job.standardOutput = pipe
    try job.run()
    let data = try pipe.fileHandleForReading.readToEnd() ?? Data()
    job.waitUntilExit()
    try #require(job.terminationStatus == 0)
    return String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init)
  }

  // Only the status query uses the host. Any attempted restore prints a fixture write.
  @Test(.enabled(if: ProcessInfo.processInfo.environment["PANEL_TEST_RECOVERY"] == "1"))
  func helperRecognizesLiveAWDLWithoutRequestingARestore() async throws {
    let up = await PulseWatchdog.interfaceUp
    try #require(up == true)
    #expect(try run("liveRead", recovery: true) == ["restored"])
  }

  @Test(arguments: ["off", "failedRead", "cancelled", "revoked"])
  func skipsUnverifiedStarts(_ scenario: String) throws {
    #expect(try run(scenario) == ["declined"])
  }

  #if DEBUG
    // vx-bot/NOTE: Only the fixture shell signals itself. The first signal interrupts
    // the simulated write. The second must leave the exit trap free to finish.
    @Test func interruptionDuringWriteRestoresOnceDespiteRepeatedTermination() throws {
      #expect(try run("interrupted") == ["down", "up at 0", "restored"])
    }

    @Test func anIgnoredPauseOrEarlyReactivationEndsWithoutAnotherWrite() throws {
      #expect(try run("ignoredPause") == ["down", "restored"])
      #expect(try run("reactivated") == ["down", "tick 1", "restored"])
    }

    @Test(arguments: ["failedConfirmation", "invalidConfirmation"])
    func aPauseWithoutAConfirmedDownStateRestoresImmediately(_ scenario: String) throws {
      #expect(try run(scenario) == ["down", "up at 0", "restored"])
    }

    @Test func elapsedDeadlineRestoresEvenWhenTheLeaseSurvivesAStall() throws {
      #expect(try run("stalled") == ["down", "up at 1", "restored"])
    }

    @Test func restoresOnLeaseLossTimeoutAndPartialFailure() throws {
      #expect(try run("lease") == ["down", "up at 1", "restored"])
      #expect(try run("timeout") == ["down", "up at 900", "restored"])
      #expect(try run("partial") == ["down", "up at 0", "restored"])
    }
  #else
    @Test func publicBuildRejectsSessionStart() throws {
      #expect(try run("normal") == ["declined"])
    }
  #endif

  @Test func explicitRestoreRechecksTheLeaseBeforeEveryWrite() throws {
    #expect(try run("expiredRestore", recovery: true) == ["retry"])
    #expect(try run("expiredRetry", recovery: true) == ["up at 0", "retry"])
  }

  @Test func restoreNeverPausesAndVerifiesActualState() throws {
    #expect(try run("cancelled", recovery: true) == ["declined"])
    #expect(try run("alreadyUp", recovery: true) == ["restored"])
    #expect(try run("recover", recovery: true) == ["up at 0", "restored"])
    #expect(try run("noEffect", recovery: true) == ["up at 0", "up at 1", "up at 2", "retry"])
  }
}
