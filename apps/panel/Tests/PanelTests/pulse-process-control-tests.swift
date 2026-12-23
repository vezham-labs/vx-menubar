import Foundation
import Testing

@testable import Panel

struct PulseProcessControlTests {
  private func target(
    start: UInt64 = 40, path: String = "/Applications/Editor.app/Contents/MacOS/Editor",
    bundle: String? = "example.editor", regular: Bool = true
  ) -> PulseProcessControl {
    PulseProcessControl(
      identity: .init(pid: 150, start: start), name: "Editor", executable: path,
      bundle: bundle, parent: nil, regular: regular)
  }

  @Test func confirmationsAreSpecificToTheProcessAndAction() {
    let editor = target()
    #expect(editor.primaryAction == .quit)
    let background = target(bundle: nil, regular: false)
    #expect(background.primaryAction == .stop)
    let force = PulseProcessControl.Request(target: editor, action: .force)
    #expect(force.message.contains("PID 150"))
    #expect(force.message.contains("Unsaved work"))
    #expect(editor.matches(target()))
    #expect(!editor.matches(nil))
    #expect(!editor.matches(target(start: 41)))
    #expect(!editor.matches(target(bundle: "example.different")))
    #expect(!editor.matches(target(path: "/Applications/Other.app/Contents/MacOS/Other")))
    #expect(!editor.matches(target(regular: false)))
  }

  @Test func restrictedLocationsRolesAndIdentitiesHaveNoProcessControls() {
    func allowed(_ path: String, app: Bool = false, bundle: String? = nil) -> Bool {
      PulseProcessControl.permitted(path, regular: app, bundle: bundle, home: "/Users/test")
    }
    #expect(allowed("/opt/homebrew/bin/worker"))
    #expect(allowed("/Users/test/bin/helper"))
    #expect(
      allowed("/Applications/Editor.app/Contents/MacOS/Editor", app: true, bundle: "example.editor")
    )
    #expect(!allowed("/Applications/Editor.app/Contents/MacOS/Editor", app: true))
    #expect(
      !allowed(
        "/Applications/Panel.app/Contents/MacOS/Panel", app: true, bundle: "app.vezham.panel"))
    #expect(!allowed("/System/Library/CoreServices/Finder", app: true, bundle: "com.apple.finder"))
    #expect(!allowed("/Applications/Tool", bundle: "com.apple.agent"))
    #expect(!allowed("/Applications/Tool", bundle: "example.networkextension"))
    #expect(!allowed("/Users/test/Library/LaunchAgents/worker"))
    #expect(!allowed("/System/Library/CoreServices/Dock"))
    #expect(!allowed("/opt/homebrew/../tool"))
    #expect(!allowed("/Users/other/bin/worker"))
    #expect(!allowed("/usr/bin/tool"))
    #expect(!allowed("/Applications/Test.app/Contents/XPCServices/Helper"))
    #expect(!allowed("/Applications/Test.app/Contents/Library/SystemExtensions/Worker"))
  }

  @Test func explanationsDescribeRealSignalsAndClearWithLoad() {
    let high = PulseProcess(id: 100, name: "WindowServer", bytes: 1, cpu: 45, category: .system)
    #expect(high.explanation.contains("displays"))
    #expect(high.highCPU)
    #expect(high.recommendation?.contains("CPU") == true)
    var helper = PulseProcess(
      id: 101, name: "Editor", bytes: 1, cpu: 3, category: .app, members: [high, high, high])
    #expect(helper.explanation.contains("2 helper processes"))
    #expect(!helper.highCPU)
    #expect(helper.recommendation == nil)
    helper.power = 54
    #expect(helper.recommendation?.contains("energy") == true)
  }
}
