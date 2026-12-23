import SwiftUI

struct PulseProcessList: View {
  let frame: PulseFrame
  let visibleRows: Int
  @State private var expanded = false
  @State private var search = ""
  @State private var order = PulseProcessOrder()
  @State private var selected: PulseProcess.Identity?
  @State private var request: PulseProcessControl.Request?
  @State private var error: String?

  private static let powerHelp =
    "Share of the process energy measured during the last update. A dash means no reading is available."

  var body: some View {
    let matches = order.rows(frame.processes, search: search)
    VStack(spacing: 6) {
      header
      if expanded {
        searchField
        HStack(spacing: 5) {
          sortButton(.name)
          Spacer(minLength: 0)
          sortButton(.pid)
          sortButton(.memory)
          sortButton(.cpu)
          sortButton(.power)
        }
      }
      if matches.isEmpty {
        Text(frame.processes.isEmpty ? "No process data available" : "No matching processes")
          .foregroundStyle(.secondary)
      } else if expanded {
        ScrollView {
          LazyVStack(spacing: 2) {
            ForEach(matches, id: \.identity) { row($0) }
          }
        }
        .frame(height: min(216, CGFloat(matches.count) * 24))
        .scrollBounceBehavior(.basedOnSize)
      } else {
        ForEach(matches.prefix(visibleRows), id: \.identity) { row($0) }
      }
      if let selected, let process = matches.first(where: { $0.identity == selected }) {
        details(process)
      }
      if let error { Text(error).font(.caption).fixedSize(horizontal: false, vertical: true) }
    }
    .font(.system(size: 12)).monospacedDigit()
    .padding(.horizontal, 14).padding(.vertical, 12)
    .panelGlass(in: PanelView.cardShape, interactive: false)
    .alert(
      "\(request?.action.rawValue ?? "Stop") \(request?.target.name ?? "this process")?",
      isPresented: Binding(get: { request != nil }, set: { if !$0 { request = nil } }),
      presenting: request
    ) { request in
      Button("Cancel", role: .cancel) {}
      Button(request.action.rawValue, role: .destructive) { submit(request) }
    } message: { request in
      Text(request.message)
    }
  }

  private var header: some View {
    HStack(spacing: 5) {
      Button {
        expanded.toggle()
        search = ""
        selected = nil
        error = nil
        if !expanded && order.field != .cpu && order.field != .memory { order.sort(by: .memory) }
      } label: {
        HStack(spacing: 4) {
          Text(expanded ? "Processes (\(frame.processes.count))" : "Top Processes")
          Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.caption2)
        }
        .contentShape(Rectangle())
      }
      .help(expanded ? "Show top processes" : "Show all processes")
      Button(action: openMonitor) { Image(systemName: "arrow.up.right.square") }
        .accessibilityLabel("Open Activity Monitor").help("Open Activity Monitor")
      Spacer(minLength: 0)
      if !expanded {
        sortButton(.memory)
        sortButton(.cpu)
        Color.clear.frame(width: 14, height: 1)
      }
    }
    .font(.system(size: 11.5, weight: .semibold))
    .lineLimit(1).minimumScaleFactor(0.85).buttonStyle(.plain)
  }

  private var searchField: some View {
    HStack {
      Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
      TextField("Search by name or PID", text: $search)
        .textFieldStyle(.plain).accessibilityLabel("Search by name or PID")
      if !search.isEmpty {
        Button {
          search = ""
        } label: {
          Image(systemName: "xmark.circle.fill")
        }
        .buttonStyle(.plain).accessibilityLabel("Clear search")
      }
    }
    .padding(.horizontal, 9).frame(height: 26)
    .background(.quaternary, in: Capsule())
    .onChange(of: search) { selected = nil }
  }

  private func width(_ field: PulseProcessOrder.Field) -> CGFloat? {
    switch field {
    case .name: nil
    case .pid: 36
    case .memory: expanded ? 59 : 72
    case .cpu: expanded ? 43 : 62
    case .power: 48
    }
  }

  private func sortButton(_ field: PulseProcessOrder.Field) -> some View {
    let active = order.field == field
    return Button {
      order.sort(by: field)
    } label: {
      HStack(spacing: 2) {
        if active {
          Image(systemName: order.descending ? "chevron.down" : "chevron.up")
            .font(.system(size: 8))
        }
        Text(field.rawValue)
      }
      .frame(width: width(field), alignment: .trailing)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .font(.system(size: expanded ? 10.5 : 11.5, weight: .semibold))
    .foregroundStyle(active ? .primary : .secondary)
    .accessibilityLabel("Sort by " + field.rawValue)
    .accessibilityValue(active ? (order.descending ? "Descending" : "Ascending") : "")
    .help(field == .power ? Self.powerHelp : "Sort by " + field.rawValue)
  }

  private func row(_ process: PulseProcess) -> some View {
    HStack(spacing: 4) {
      reading(process)
      if !expanded {
        Menu {
          actions(process)
        } label: {
          Image(systemName: "ellipsis").frame(width: 14, height: 18)
        }
        .menuIndicator(.hidden).menuStyle(.borderlessButton).fixedSize()
        .accessibilityLabel("Actions for " + process.name)
      }
    }
  }

  private func reading(_ process: PulseProcess) -> some View {
    let pinned = order.pins.contains(process.identity)
    let showing = process.identity == selected
    return Button {
      selected = showing ? nil : process.identity
      error = nil
    } label: {
      HStack(spacing: 5) {
        ProcessIcon(process: process, pinned: pinned)
        Text(process.name).truncationMode(.tail).frame(maxWidth: .infinity, alignment: .leading)
        if expanded {
          Text(String(process.id)).foregroundStyle(.secondary).frame(
            width: width(.pid), alignment: .trailing)
        }
        Text(PulseFormat.memory(process.bytes)).frame(width: width(.memory), alignment: .trailing)
        Text(process.cpu.map { String(format: "%.1f", $0) } ?? "—")
          .foregroundStyle(process.highCPU ? Color.orange : .primary)
          .fontWeight(process.highCPU ? .semibold : .regular)
          .frame(width: width(.cpu), alignment: .trailing)
        if expanded { Text(power(process)).frame(width: width(.power), alignment: .trailing) }
      }
      .font(.system(size: expanded ? 11 : 12))
      .lineLimit(1).minimumScaleFactor(0.8)
      .frame(height: expanded ? 22 : 18)
      .background { if showing { RoundedRectangle(cornerRadius: 5).fill(.quaternary) } }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .contextMenu { actions(process) }
    .help("\(process.name) · PID \(String(process.id))")
    .accessibilityHint("Show details and actions")
  }

  private func details(_ process: PulseProcess) -> some View {
    let target = PulseProcessControl.inspect(process)
    return VStack(alignment: .leading, spacing: 5) {
      Divider()
      HStack(spacing: 8) {
        Text(process.name).fontWeight(.semibold).lineLimit(2)
        Spacer(minLength: 0)
        pinButton(process).labelStyle(.iconOnly)
        Menu {
          actions(process)
        } label: {
          Image(systemName: "ellipsis.circle")
        }
        .menuIndicator(.hidden).fixedSize().accessibilityLabel("Process actions")
        Button {
          selected = nil
        } label: {
          Image(systemName: "xmark")
        }
        .accessibilityLabel("Close process details")
      }.buttonStyle(.plain)
      Text("\(process.category.rawValue) · PID \(String(process.id))")
      Text("Power share \(power(process))").help(Self.powerHelp)
      if let parent = target?.parent { Text("Parent · " + parent) }
      Text(process.explanation).foregroundStyle(.secondary)
      if let advice = process.recommendation { Text(advice).fontWeight(.medium) }
      if target == nil {
        Label("Protected or unavailable", systemImage: "lock")
          .foregroundStyle(.secondary)
      }
    }
    .font(.caption).fixedSize(horizontal: false, vertical: true)
  }

  private func power(_ process: PulseProcess) -> String {
    process.power.map { String(format: "%.1f%%", $0) } ?? "—"
  }

  private func pinButton(_ process: PulseProcess) -> some View {
    let pinned = order.pins.contains(process.identity)
    return Button {
      order.togglePin(process)
    } label: {
      Label(pinned ? "Unpin" : "Pin", systemImage: pinned ? "pin.slash" : "pin")
    }
    .help(pinned ? "Unpin" : "Pin to top")
  }

  @ViewBuilder
  private func actions(_ process: PulseProcess) -> some View {
    Button("Why is this running?") {
      selected = process.identity
      error = nil
    }
    pinButton(process)
    Button("Copy Name") { copy(process.name) }
    Button("Copy PID") { copy(String(process.id)) }
    Divider()
    if process.bundleID != nil {
      Button("Show in Finder") {
        guard let url = runningApp(process)?.bundleURL else {
          error = "The app is no longer available."
          return
        }
        NSWorkspace.shared.activateFileViewerSelecting([url])
      }
    }
    Button("Open Activity Monitor", action: openMonitor)
    if let target = PulseProcessControl.inspect(process) {
      Divider()
      Button(target.primaryAction.rawValue + "…", role: .destructive) {
        request = .init(target: target, action: target.primaryAction)
      }
      Button("Force Quit…", role: .destructive) {
        request = .init(target: target, action: .force)
      }
    }
  }

  private func runningApp(_ process: PulseProcess) -> NSRunningApplication? {
    guard let app = NSRunningApplication(processIdentifier: process.id), !app.isTerminated,
      process.matches(
        startTime: PulseProcesses.usage(process.id)?.ri_proc_start_abstime,
        identifier: app.bundleIdentifier)
    else { return nil }
    return app
  }

  private func submit(_ request: PulseProcessControl.Request) {
    guard let process = frame.processes.first(where: { $0.identity == request.target.identity }),
      request.target.execute(request.action, process: process)
    else {
      error =
        "Couldn’t stop \(request.target.name). It may have changed or quit. Check Activity Monitor."
      return
    }
    error = nil
  }

  private func copy(_ value: String) {
    let pasteboard = NSPasteboard.general
    pasteboard.clearContents()
    pasteboard.setString(value, forType: .string)
  }

  private func openMonitor() {
    if let url = NSWorkspace.shared.urlForApplication(
      withBundleIdentifier: "com.apple.ActivityMonitor")
    {
      NSWorkspace.shared.open(url)
    }
  }
}

private struct ProcessIcon: View {
  let process: PulseProcess
  let pinned: Bool
  @State private var icon: NSImage?

  var body: some View {
    Group {
      if pinned {
        Image(systemName: "pin.fill").foregroundStyle(Color.accentColor)
      } else if let icon {
        Image(nsImage: icon).resizable()
      } else {
        Image(systemName: process.category == .system ? "gearshape" : "app.dashed")
          .foregroundStyle(.secondary)
      }
    }
    .frame(width: 15, height: 15)
    .accessibilityHidden(!pinned).accessibilityLabel("Pinned")
    .onAppear {
      if process.bundleID != nil {
        icon = NSRunningApplication(processIdentifier: process.id)?.icon
      }
    }
  }
}
