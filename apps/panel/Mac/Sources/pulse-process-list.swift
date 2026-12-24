import SwiftUI

extension PulseProcessOrder {
  // vx-bot/NOTE: The compact menu needs just three or five rows. Keep the
  // visible prefix ordered with the expanded list's exact pin and tie rules.
  func compactRows(_ processes: [PulseProcess], limit: Int) -> [PulseProcess] {
    guard limit > 0 else { return [] }
    var result = [PulseProcess]()
    for process in processes {
      if result.count == limit {
        guard precedes(process, result[limit - 1]) else { continue }
        result.removeLast()
      }
      let index = result.firstIndex { precedes(process, $0) } ?? result.endIndex
      result.insert(process, at: index)
    }
    return result
  }
}

struct PulseProcessList: View {
  let processes: [PulseProcess]
  let visibleRows: Int
  let dashboard: Bool
  @State private var expanded: Bool
  @State private var search = ""
  @FocusState private var searchFocused: Bool
  @State private var individual = false
  @State private var overview = true
  @State private var selectedMember: PulseProcess.Identity?
  @State private var order = PulseProcessOrder()
  @State private var selected: PulseProcess.Identity?
  @State private var request: PulseProcessControl.Request?
  @State private var error: String?

  init(processes: [PulseProcess], visibleRows: Int, dashboard: Bool = false) {
    self.processes = processes
    self.visibleRows = visibleRows
    self.dashboard = dashboard
    _expanded = State(initialValue: dashboard)
  }

  private static let scoreHelp =
    "macOS top power score. Higher means more activity. A ≥ marks an incomplete group total. A dash means no reading."
  private static let cpuHelp =
    "100% is one CPU core. A process using several cores can exceed 100%."
  private static let powerHelp =
    "Share of the process energy measured during the last update. A dash means no reading is available."

  private var query: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }
  private var searchingPID: Bool { !query.isEmpty && query.allSatisfy(\.isNumber) }
  private var byPID: Bool { expanded && (individual || searchingPID) }

  private var filtering: Bool { expanded && overview && !byPID && query.isEmpty }

  var body: some View {
    let rows =
      byPID
      ? processes.flatMap(\.individualRows)
      : order.visibleGroups(processes, filtered: filtering, selected: selected)
    let matches =
      expanded
      ? order.rows(rows, search: query)
      : order.compactRows(rows, limit: visibleRows)
    VStack(spacing: 6) {
      if let selected {
        if let group = (expanded ? matches : rows).first(where: { $0.identity == selected }),
          let process = focus(in: group)
        {
          details(process, group: group)
        } else {
          Text("This process is no longer in the list.").foregroundStyle(.secondary)
          Button("Back to processes", action: closeDetails)
        }
      } else {
        header(count: expanded ? matches.count : rows.count)
        list(matches, rows: rows)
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

  @ViewBuilder private func list(_ matches: [PulseProcess], rows: [PulseProcess]) -> some View {
    if expanded {
      if !dashboard { searchField }
      HStack(spacing: 5) {
        sortButton(.name)
        Spacer(minLength: 0)
        sortButton(.pid)
        sortButton(.memory)
        sortButton(.cpu)
        sortButton(.powerScore)
        if dashboard {
          sortButton(.power)
          Color.clear.frame(width: 18, height: 1)
        }
      }
    }
    if matches.isEmpty {
      Text(rows.isEmpty ? "No process data available" : "No matching processes")
        .foregroundStyle(.secondary)
    } else if expanded {
      ScrollView {
        LazyVStack(spacing: 2) {
          ForEach(matches, id: \.identity) { row($0) }
        }
      }
      .frame(
        height: dashboard
          ? CGFloat(max(1, visibleRows)) * 28 : min(216, CGFloat(matches.count) * 24)
      )
      .scrollBounceBehavior(.basedOnSize)
    } else {
      ForEach(matches, id: \.identity) { row($0) }
    }
    if query.isEmpty, let drain = PulseProcess.topDrain(in: rows) {
      Button {
        selected = drain.identity
      } label: {
        HStack(spacing: 5) {
          Label(drain.sustainedDrain ? "Sustained drain" : "Top drain", systemImage: "bolt.fill")
            .foregroundStyle(.secondary)
          Spacer(minLength: 0)
          Text(drain.name).lineLimit(1)
          Text(power(drain)).fontWeight(.medium)
        }.contentShape(Rectangle())
      }
      .font(.caption).buttonStyle(.plain)
      .help(drain.activitySummary ?? Self.powerHelp)
      .accessibilityHint("Inspect the largest share of sampled process energy")
    }
  }

  private func header(count: Int) -> some View {
    HStack(spacing: 5) {
      if dashboard {
        Text("Processes (\(count))").font(.headline)
      } else {
        Button {
          expanded.toggle()
          search = ""
          selected = nil
          error = nil
          if !expanded && order.field != .cpu && order.field != .memory { order.sort(by: .memory) }
        } label: {
          HStack(spacing: 4) {
            Text(expanded ? "Processes (\(count))" : "Top Processes")
            Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.caption2)
          }
          .contentShape(Rectangle())
        }
        .help(expanded ? "Show top processes" : "Expand processes")
      }
      Button(action: openMonitor) { Image(systemName: "arrow.up.right.square") }
        .accessibilityLabel("Open Activity Monitor").help("Open Activity Monitor")
      Spacer(minLength: 0)
      if expanded {
        if dashboard { searchField.frame(maxWidth: 240) }
        if !byPID && query.isEmpty {
          Button {
            overview.toggle()
          } label: {
            Image(
              systemName: overview
                ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
          }
          .accessibilityLabel(overview ? "Show all groups" : "Show top groups")
          .help(
            overview
              ? "Showing the top 100 groups by memory and up to 100 by recent activity, plus pins. Show all groups."
              : "Showing all groups. Show top memory and activity groups.")
        }
        Button {
          individual.toggle()
        } label: {
          Label(byPID ? "By PID" : "Grouped", systemImage: byPID ? "list.bullet" : "square.stack")
        }
        .disabled(searchingPID)
        .help(
          searchingPID
            ? "PID search includes individual processes"
            : "Switch between grouped apps and individual processes")
      } else {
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
      if dashboard {
        Button {
          searchFocused = true
        } label: {
          Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
        }
        .keyboardShortcut("f", modifiers: .command)
        .accessibilityLabel("Find processes").help("Find processes (⌘F)")
      } else {
        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
      }
      TextField("Search by name or PID", text: $search)
        .focused($searchFocused)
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
    case .pid: dashboard ? 58 : 36
    case .memory: dashboard ? 90 : (expanded ? 59 : 72)
    case .cpu: dashboard ? 128 : (expanded ? 63 : 72)
    case .power, .powerScore: dashboard ? 78 : 48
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
    .font(.system(size: expanded && !dashboard ? 10.5 : 11.5, weight: .semibold))
    .foregroundStyle(active ? .primary : .secondary)
    .accessibilityLabel(field == .powerScore ? "Sort by power score" : "Sort by " + field.rawValue)
    .accessibilityValue(active ? (order.descending ? "Descending" : "Ascending") : "")
    .help(
      field == .powerScore
        ? Self.scoreHelp
        : field == .power
          ? Self.powerHelp : field == .cpu ? Self.cpuHelp : "Sort by " + field.rawValue)
  }

  @ViewBuilder
  private func row(_ process: PulseProcess) -> some View {
    if process.isSystemSnapshot {
      Button {
        selected = process.identity
        error = nil
      } label: {
        HStack(spacing: 4) {
          readings(process)
          if !expanded || dashboard {
            Image(systemName: "lock").foregroundStyle(.secondary).frame(width: dashboard ? 19 : 14)
          }
        }
      }
      .buttonStyle(.plain)
      .contextMenu { actions(process) }
      .help("Read-only system details · PID \(process.id) · Power score \(process.scoreText)")
      .accessibilityHint("Show read-only system details")
    } else {
      HStack(spacing: 4) {
        Button {
          selected = process.identity
          error = nil
        } label: {
          readings(process)
        }
        .buttonStyle(.plain)
        .contextMenu { actions(process) }
        .help(
          process.isExecutableGroup
            ? "\(process.name) · \(process.members.count) processes · representative PID \(String(process.displayedPID))"
            : "\(process.name) · PID \(String(process.id))"
        )
        .accessibilityHint("Show details and actions")
        if !expanded || dashboard {
          Menu {
            actions(process)
          } label: {
            Image(systemName: "ellipsis").frame(width: dashboard ? 19 : 14, height: 18)
          }
          .menuIndicator(.hidden).menuStyle(.borderlessButton).fixedSize()
          .accessibilityLabel("Actions for " + process.name)
        }
      }
    }
  }

  private func readings(_ process: PulseProcess) -> some View {
    HStack(spacing: 5) {
      ProcessIcon(process: process, pinned: order.pins.contains(process.identity))
      HStack(spacing: 4) {
        Text(process.name).truncationMode(.tail)
        if expanded && process.isExecutableGroup {
          Text("×\(process.members.count)").font(.caption).foregroundStyle(.secondary)
            .accessibilityLabel("\(process.members.count) processes")
        }
      }.frame(maxWidth: .infinity, alignment: .leading)
      if let summary = process.activitySummary {
        Image(systemName: process.sustainedCPU ? "cpu.fill" : "bolt.fill")
          .foregroundStyle(.orange).accessibilityLabel(summary).help(summary)
      }
      if expanded {
        Text(String(process.displayedPID))
          .accessibilityLabel(
            process.isExecutableGroup
              ? "Representative PID \(String(process.displayedPID))" : "PID \(String(process.id))"
          )
          .foregroundStyle(.secondary).frame(width: width(.pid), alignment: .trailing)
      }
      Text(PulseFormat.memory(process.bytes, pending: process.memoryPending)).frame(
        width: width(.memory), alignment: .trailing)
      cpuReading(process)
      if expanded {
        Text(process.scoreText)
          .frame(width: width(.powerScore), alignment: .trailing)
          .accessibilityLabel("Power score \(process.scoreText)")
        if dashboard {
          Text(power(process)).frame(width: width(.power), alignment: .trailing)
            .accessibilityLabel("Energy share \(power(process))")
        }
      }
    }
    .font(.system(size: dashboard ? 13 : (expanded ? 11 : 12)))
    .lineLimit(1).minimumScaleFactor(0.8)
    .frame(height: dashboard ? 26 : (expanded ? 22 : 18))
    .contentShape(Rectangle())
  }

  private func cpuReading(_ process: PulseProcess) -> some View {
    let tint: Color = (process.cpu ?? 0) >= 80 ? .red : (process.highCPU ? .orange : .secondary)
    return HStack(spacing: 4) {
      if let cpu = process.cpu {
        ProgressView(value: min(max(cpu, 0), 100), total: 100)
          .progressViewStyle(.linear).controlSize(.small).tint(tint)
          .frame(maxWidth: .infinity).accessibilityHidden(true)
      }
      Text(
        process.cpu.map { String(format: "%.1f", $0) } ?? (process.isSystemSnapshot ? "n/a" : "—")
      )
      .foregroundStyle(process.highCPU ? tint : Color.primary)
      .fontWeight(process.highCPU ? .semibold : .regular)
      .frame(width: dashboard ? 55 : (expanded ? 39 : 43), alignment: .trailing)
    }
    .frame(width: width(.cpu), alignment: .trailing)
    .help(Self.cpuHelp)
  }

  private func closeDetails() {
    selected = nil
    selectedMember = nil
    error = nil
  }

  private func focus(in group: PulseProcess) -> PulseProcess? {
    guard let selectedMember else { return group }
    return group.individualRows.first { $0.identity == selectedMember }
  }

  private func details(_ process: PulseProcess, group: PulseProcess) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 8) {
        Button(action: closeDetails) {
          Image(systemName: "chevron.left")
        }.accessibilityLabel("Back to processes")
        ProcessIcon(process: process, pinned: order.pins.contains(process.identity))
        Text(process.name).fontWeight(.semibold).lineLimit(2)
        Spacer(minLength: 0)
        if process.isSystemSnapshot {
          Image(systemName: "lock").accessibilityLabel("Read only")
        } else {
          pinButton(process).labelStyle(.iconOnly)
          Menu {
            actions(process)
          } label: {
            Image(systemName: "ellipsis.circle")
          }
          .menuIndicator(.hidden).fixedSize().accessibilityLabel("Process actions")
        }
      }.buttonStyle(.plain)
      if !group.members.isEmpty {
        Picker("Inspect", selection: $selectedMember) {
          Text("All \(group.members.count) processes").tag(PulseProcess.Identity?.none)
          ForEach(group.members, id: \.identity) { member in
            Text("\(member.name) · \(String(member.id))").tag(Optional(member.identity))
          }
        }.controlSize(.small)
      }
      HStack {
        Text(PulseFormat.memory(process.bytes, pending: process.memoryPending))
        Spacer()
        Text(process.cpu.map { String(format: "%.1f%% CPU", $0) } ?? "— CPU").help(Self.cpuHelp)
        Spacer()
        Text("Power \(process.scoreText)").help(Self.scoreHelp)
      }.fontWeight(.medium)
      if process.power != nil {
        Text("Measured energy share \(power(process))").foregroundStyle(.secondary).help(
          Self.powerHelp)
      }
      if process.partialPowerScore {
        Text("Power score includes measured processes only.").foregroundStyle(.secondary)
      }
      if process.isSystemSnapshot {
        Text("PID \(String(process.id)) · read only").foregroundStyle(
          .secondary)
        if process.memoryPending {
          Text("Waiting for a memory reading.").foregroundStyle(.secondary)
        }
      }
      if let summary = process.activitySummary {
        Label(summary, systemImage: "clock").fontWeight(.medium)
      }
      if !process.members.isEmpty {
        let breakdown = process.memberBreakdown
        ForEach(breakdown.prefix(4), id: \.name) { part in
          HStack {
            Text("\(part.count) × \(part.name)").lineLimit(1)
            Spacer()
            Text(PulseFormat.memory(part.bytes, pending: part.memoryPending))
          }.foregroundStyle(.secondary)
        }
        if breakdown.count > 4 {
          Text("Plus \(breakdown.count - 4) more process types").foregroundStyle(.secondary)
        }
      }
      if process.memoryPending && !process.members.isEmpty {
        Text("Waiting for system memory readings. The total shows measured processes so far.")
          .foregroundStyle(.secondary)
      }
      Text(process.explanation).foregroundStyle(.secondary)
      if let advice = process.recommendation { Text(advice).fontWeight(.medium) }
      if !process.isExecutableGroup && !process.isSystemSnapshot {
        Divider()
        PulseProcessInspector(process: process).id(process.identity)
        if PulseProcessControl.inspect(process) == nil {
          Label("Protected or unavailable", systemImage: "lock")
            .foregroundStyle(.secondary)
        }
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
      Label(pinned ? "Unpin Row" : "Pin Row", systemImage: pinned ? "pin.slash" : "pin")
    }
    .help(pinned ? "Unpin" : "Pin to top")
  }

  // vx-bot/NOTE: SwiftUI constructs each row's context menu builder on every
  // refresh. Let the menu request its contents before inspecting the process.
  private struct ActionMenu<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View { content() }
  }

  private func actions(_ process: PulseProcess) -> some View {
    ActionMenu { actionItems(process) }
  }

  @ViewBuilder
  private func actionItems(_ process: PulseProcess) -> some View {
    Button("Why is this running?") {
      if selected == nil { selected = process.identity }
      error = nil
    }
    if process.isExecutableGroup {
      Button("Copy PIDs") { copy(process.members.map { String($0.id) }.joined(separator: ", ")) }
    } else {
      Button("Copy PID") { copy(String(process.id)) }
    }
    Button("Copy Process Name") { copy(process.name) }
    if process.category != .system {
      Button("Reveal in Finder") {
        guard let url = revealURL(process) else {
          error = "The process changed, quit or has no accessible location."
          return
        }
        NSWorkspace.shared.activateFileViewerSelecting([url])
      }
    }
    pinButton(process)
    Divider()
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

  private func revealURL(_ process: PulseProcess) -> URL? {
    let pid = process.id
    guard pid > 1, process.start > 0, !process.isSystemSnapshot, process.category != .system,
      let info = PulseProcesses.info(pid), info.pbi_uid == getuid(), info.pbi_ruid == getuid(),
      let path = PulseProcessControl.path(pid), path.hasPrefix("/"),
      PulseProcesses.usage(pid)?.ri_proc_start_abstime == process.start
    else { return nil }
    if let service = process.serviceURL {
      return path.hasPrefix(service.path + "/Contents/MacOS/") ? service : nil
    }
    if let bundle = process.bundleID {
      guard let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated,
        app.bundleIdentifier == bundle, app.executableURL?.path == path,
        PulseProcesses.usage(pid)?.ri_proc_start_abstime == process.start
      else { return nil }
      if let package = app.bundleURL { return package }
    }
    return URL(filePath: path)
  }

  private func submit(_ request: PulseProcessControl.Request) {
    guard
      let process = processes.flatMap(\.individualRows).first(where: {
        $0.identity == request.target.identity
      }),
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
    .onChange(of: process.serviceURL, initial: true) { _, serviceURL in
      if let serviceURL {
        icon = NSWorkspace.shared.icon(forFile: serviceURL.path)
      } else if process.bundleID != nil {
        icon = NSRunningApplication(processIdentifier: process.id)?.icon
      } else {
        icon = nil
      }
    }
  }
}
