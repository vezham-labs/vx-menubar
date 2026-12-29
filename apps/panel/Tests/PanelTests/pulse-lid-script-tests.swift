import Foundation
import Testing

@testable import Panel

// Keep shell fixtures off the main actor so gesture delivery can run on schedule.
@Suite(.serialized)
struct PulseLidScriptTests {
  // vx-bot/NOTE: fd 3 records simulated writes even when normal output is redirected.
  // All fake state stays in this one shell. Its environment has no executable search path.
  private static let fixture = #"""
    exec 3>&1
    disabled=0
    ticks=0
    checks=0
    case "$SCENARIO" in occupied|recover|expiredRestore|expiredRetry) disabled=1 ;; esac

    fixture_alive() {
      if [ "$1" = 202 ]; then
        case "$SCENARIO" in
          cancelled) return 1 ;;
          expiredRestore) checks=$((checks+1)); [ "$checks" -lt 2 ] || return 1 ;;
          expiredRetry) [ "$ticks" -eq 0 ] || return 1 ;;
          lease) if [ "$ticks" -gt 0 ]; then printf 'lease-ended\n' >&3; return 1; fi ;;
        esac
      fi
      return 0
    }

    fixture_sleep() {
      ticks=$((ticks + 1))
      if [ "$ticks" -gt 12 ]; then printf 'overrun\n' >&3; return 1; fi
      if [ "$SCENARIO" = timer ]; then remaining=1; fi
      if [ "$SCENARIO" = stalled ]; then SECONDS=901; fi
      return 0
    }

    fixture_power() {
      # Only fixed, read-only queries reach the host. Never forward helper arguments.
      if [ "$SCENARIO" = liveRead ]; then
        case "$*" in
          "-g") /usr/bin/pmset -g ;;
          "-g batt") /usr/bin/pmset -g batt ;;
          "-a disablesleep 1") printf 'would-enable\n' >&3; return 1 ;;
          *) printf 'unexpected\n' >&3; return 1 ;;
        esac
        return
      fi
      case "$*" in
        "-g")
          printf 'System-wide power settings:\n'
          case "$SCENARIO" in
            absent) return 0 ;;
            malformed) printf ' SleepDisabled 0 extra\n'; return 0 ;;
            unknown) printf ' SleepDisabled 2\n'; return 0 ;;
            duplicate) printf ' SleepDisabled 0\n' ;;
            conflict) printf ' SleepDisabled 1\n' ;;
            failedRead) printf ' SleepDisabled 0\n'; return 1 ;;
          esac
          printf ' SleepDisabled\t\t%s\n' "$disabled" ;;
        "-g batt")
          case "$SCENARIO" in
            battery) printf "Now drawing from 'Battery Power'\n"; return 0 ;;
            failedAC) printf "Now drawing from 'AC Power'\n"; return 1 ;;
            unplug|retry|noEffect)
              if [ "$disabled" = 1 ]; then
                printf 'unplugged\n' >&3
                printf "Now drawing from 'Battery Power'\n"
                return 0
              fi ;;
          esac
          printf "Now drawing from 'AC Power'\n -InternalBattery-0 31%%; charging\n" ;;
        "-a disablesleep 1")
          printf 'enable\n' >&3
          disabled=1
          if [ "$SCENARIO" = interrupted ]; then
            kill -TERM "$$"
            printf 'continued after termination\n' >&3
          fi
          if [ "$SCENARIO" = partial ]; then return 1; fi ;;
        "-a disablesleep 0")
          printf 'reset\n' >&3
          case "$SCENARIO" in
            retry) return 1 ;;
            noEffect|expiredRetry) return 0 ;;
          esac
          if [ "$SCENARIO" = interrupted ]; then kill -TERM "$$"; fi
          disabled=0 ;;
        *) printf 'unexpected\n' >&3; return 1 ;;
      esac
    }
    """#

  private func run(_ scenario: String, restoreOnly: Bool = false) throws -> [String] {
    let original = PulseLidCommand.script(parent: 101, lease: 202, restoreOnly: restoreOnly)
    let mock =
      original
      .replacingOccurrences(of: "/usr/bin/pmset", with: "fixture_power")
      .replacingOccurrences(of: "/bin/sleep", with: "fixture_sleep")
      .replacingOccurrences(of: "kill -0", with: "fixture_alive")
    let reviewed =
      mock
      .replacingOccurrences(of: "/usr/bin/awk", with: "")
      .replacingOccurrences(of: "/dev/null", with: "")
      .replacingOccurrences(of: "/^[01]$/", with: "")
    try #require(!reviewed.contains("/"))
    try #require(!reviewed.contains("pmset") && !reviewed.contains("kill"))
    try #require(!reviewed.contains("PATH=") && !reviewed.contains("system("))
    let process = Process()
    process.executableURL = URL(filePath: "/bin/sh")
    process.environment = ["SCENARIO": scenario, "PATH": "/dev/null", "LC_ALL": "C"]
    process.arguments = ["-c", Self.fixture + "\n" + mock]
    process.standardInput = FileHandle.nullDevice
    let output = Pipe()
    process.standardOutput = output
    try process.run()
    let data = try output.fileHandleForReading.readToEnd() ?? Data()
    process.waitUntilExit()
    try #require(process.terminationStatus == 0)
    return String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init)
  }

  @Test(.enabled(if: ProcessInfo.processInfo.environment["PANEL_TEST_RECOVERY"] == "1"))
  func helperAgreesWithLiveSleepAndPowerStatus() async throws {
    try #require(PulseLidOverride.readSleepFlag() == false)
    #expect(try run("liveRead", restoreOnly: true) == ["restored"])
    #if DEBUG
      let powered = await PulseDeskState.current().powered
      let expected = powered ? ["would-enable", "restored"] : ["declined"]
    #else
      let expected = ["declined"]
    #endif
    #expect(try run("liveRead") == expected)
  }

  @Test(arguments: [
    "occupied", "absent", "malformed", "unknown", "duplicate", "conflict",
    "failedRead", "battery", "failedAC", "cancelled",
  ])
  func declinesWithoutChangingTheSetting(_ scenario: String) throws {
    #expect(try run(scenario) == ["declined"])
  }

  // vx-bot/NOTE: Advance only the unprivileged gate's clock after its first
  // heartbeat, keeping the writer open throughout simulated late approval.
  @Test(arguments: [false, true])
  func approvalTimeCountsAgainstTheIndependentDeadline(restoreOnly: Bool) async throws {
    let pipe = Pipe()
    let writer = pipe.fileHandleForWriting
    defer { try? writer.close() }
    let gate = Process()
    try PulseAdminHeartbeat.configure(gate, writer: writer, restoreOnly: restoreOnly)
    let limit = restoreOnly ? 90 : 900
    #expect(PulseAdminHeartbeat.limit(restoreOnly: restoreOnly) == limit)
    var arguments = try #require(gate.arguments)
    try #require(arguments.count == 2 && arguments[1].hasSuffix("\ndone"))
    arguments[1] = arguments[1].replacingOccurrences(
      of: "\ndone", with: "\n  SECONDS=\(limit)\ndone")
    gate.arguments = arguments
    gate.standardInput = pipe
    gate.standardOutput = FileHandle.nullDevice
    gate.standardError = FileHandle.nullDevice
    try gate.run()
    try #require(PulseAdminHeartbeat.send(writer))
    for _ in 0..<50 where gate.isRunning {
      try await Task.sleep(for: .milliseconds(50))
    }
    try #require(!gate.isRunning)
    #expect(!PulseAdminHeartbeat.send(writer))
  }

  // This launches just the unprivileged gate. No approval or sleep change.
  @Test func expiredHeartbeatCannotBeRevivedByALateWriter() async throws {
    let pipe = Pipe()
    let writer = pipe.fileHandleForWriting
    let gate = Process()
    try PulseAdminHeartbeat.configure(gate, writer: writer, restoreOnly: false)
    gate.standardInput = pipe
    gate.standardOutput = FileHandle.nullDevice
    gate.standardError = FileHandle.nullDevice
    try gate.run()
    defer { try? writer.close() }
    try await Task.sleep(for: .seconds(4))
    try #require(PulseAdminHeartbeat.send(writer))
    try await Task.sleep(for: .seconds(7))
    #expect(gate.isRunning)
    for _ in 0..<35 where gate.isRunning {
      try await Task.sleep(for: .milliseconds(200))
    }
    try #require(!gate.isRunning)
    #expect(!PulseAdminHeartbeat.send(writer))
  }

  #if DEBUG
    // vx-bot/NOTE: Only the fixture shell signals itself. The first signal interrupts
    // the simulated write. The second must leave the exit trap free to finish.
    @Test func interruptionDuringWriteRestoresOnceDespiteRepeatedTermination() throws {
      #expect(try run("interrupted") == ["enable", "reset", "restored"])
    }

    @Test func restoresOnUnplugAndLeaseLoss() throws {
      #expect(try run("unplug") == ["enable", "unplugged", "reset", "restored"])
      #expect(try run("lease") == ["enable", "lease-ended", "reset", "restored"])
    }

    @Test func expiresAndCleansUpEvenOnAPartiallyFailedEnable() throws {
      let script = PulseLidCommand.script(parent: 101, lease: 202, restoreOnly: false)
      #expect(script.contains("remaining=900"))
      #expect(try run("timer") == ["enable", "reset", "restored"])
      #expect(try run("stalled") == ["enable", "reset", "restored"])
      #expect(try run("partial") == ["enable", "reset", "restored"])
    }

    @Test(arguments: ["retry", "noEffect"])
    func verifiesEveryRestoreAndBoundsRetries(_ scenario: String) throws {
      #expect(try run(scenario) == ["enable", "unplugged", "reset", "reset", "reset", "retry"])
    }
  #else
    @Test func publicBuildRejectsSessionStart() throws {
      #expect(try run("normal") == ["declined"])
    }
  #endif

  @Test func explicitRecoveryRechecksTheLeaseBeforeEveryWrite() throws {
    #expect(try run("expiredRestore", restoreOnly: true) == ["retry"])
    #expect(try run("expiredRetry", restoreOnly: true) == ["reset", "retry"])
  }

  @Test func explicitRecoveryIsIdempotentAndNeverEnablesTheOverride() throws {
    #expect(try run("recover", restoreOnly: true) == ["reset", "restored"])
    #expect(try run("clear", restoreOnly: true) == ["restored"])
    #expect(try run("unknown", restoreOnly: true) == ["retry"])
  }
}
