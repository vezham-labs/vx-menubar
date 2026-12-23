import SwiftUI

struct PulseProcessInspector: View {
  let process: PulseProcess
  @State private var snapshot: PulseProcessInspection?
  @State private var failed = false
  @State private var showFiles = false
  @State private var showChildren = false
  @State private var revision = 0
  @State private var copied = false

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 8) {
        Text(process.members.isEmpty ? "Process details" : "Main process")
          .fontWeight(.semibold)
        Spacer()
        if let snapshot {
          Text(snapshot.sampledAt, format: .dateTime.hour().minute().second()).foregroundStyle(
            .secondary)
          Button {
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            copied = pasteboard.setString(snapshot.summary(for: process), forType: .string)
          } label: {
            Image(systemName: copied ? "checkmark" : "doc.on.doc")
          }
          .accessibilityLabel(copied ? "Summary copied" : "Copy summary")
          .help("Copy summary without file or folder paths")
        }
        Button {
          revision += 1
        } label: {
          Image(systemName: "arrow.clockwise")
        }
        .accessibilityLabel("Refresh process details").help("Refresh process details")
      }.buttonStyle(.plain)
      if let snapshot {
        content(snapshot)
      } else if failed {
        Text("This process ended or macOS restricted its details.").foregroundStyle(.secondary)
      } else {
        ProgressView().controlSize(.small)
      }
    }
    .task(id: revision) {
      copied = false
      let process = process
      let includePaths = showFiles
      let result = await Task.detached(priority: .utility) {
        PulseProcessInspection.read(process, includePaths: includePaths)
      }.value
      guard !Task.isCancelled else { return }
      snapshot = result
      failed = result == nil
    }
  }

  @ViewBuilder private func content(_ data: PulseProcessInspection) -> some View {
    HStack {
      Text("PID \(String(process.id))")
      Text("· \(data.owner)")
      Spacer()
      if let threads = data.threads { Text("\(threads) threads") }
    }
    Text(data.origin.explanation).foregroundStyle(.secondary)
    if let agent = data.agent {
      location("Matching launch agent", agent.description)
        .help(
          "This definition matches the executable. Its registration and launch trigger are unknown."
        )
    }
    LabeledContent("Keeping awake", value: data.assertions?.description ?? "unavailable")
      .help("Active sleep assertions held by this PID when sampled")
    if let started = data.started {
      LabeledContent("Started", value: started.formatted(date: .abbreviated, time: .standard))
    }
    LabeledContent("Disk read", value: data.read)
    LabeledContent("Disk written", value: data.written)
      .help("Disk totals since this process started")
    if let path = data.executable { location("Executable", path) }
    if let directory = data.directory { location("Working folder", directory) }
    if !data.parents.isEmpty {
      Text("Parent chain").fontWeight(.medium)
      Text(data.parents.map(\.label).joined(separator: "  ←  "))
        .foregroundStyle(.secondary).textSelection(.enabled)
    }
    DisclosureGroup("Children (\(data.children.count))", isExpanded: $showChildren) {
      if !data.children.isEmpty {
        ScrollView {
          LazyVStack(alignment: .leading, spacing: 3) {
            ForEach(data.children) { child in Text(child.label).textSelection(.enabled) }
          }.frame(maxWidth: .infinity, alignment: .leading)
        }.frame(height: min(100, CGFloat(data.children.count) * 18))
      } else {
        Text("No visible child processes").foregroundStyle(.secondary)
      }
    }
    if let files = data.files {
      DisclosureGroup("Open files (\(files.count))", isExpanded: $showFiles) {
        if files.paths.isEmpty {
          Text("No file paths available").foregroundStyle(.secondary)
        } else {
          ScrollView {
            LazyVStack(alignment: .leading, spacing: 4) {
              ForEach(files.paths, id: \.self) { path in
                Text(path).lineLimit(1).truncationMode(.middle).textSelection(.enabled).help(path)
              }
            }.frame(maxWidth: .infinity, alignment: .leading)
          }.frame(height: min(112, CGFloat(files.paths.count) * 19))
        }
        Text(
          files.truncated
            ? "Showing available paths from the first 512 file handles."
            : "Repeated paths are listed once."
        )
        .foregroundStyle(.secondary)
      }
      .onChange(of: showFiles) { revision += 1 }
    } else {
      LabeledContent("Open files", value: "unavailable")
    }
  }

  private func location(_ label: String, _ value: String) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(label).fontWeight(.medium)
      Text(value).textSelection(.enabled).foregroundStyle(.secondary)
    }
  }
}

extension PulseProcessInspection {
  var read: String { Self.format(bytesRead) }
  var written: String { Self.format(bytesWritten) }

  private static func format(_ bytes: UInt64) -> String {
    ByteCountFormatter.string(fromByteCount: Int64(clamping: bytes), countStyle: .file)
  }

  func summary(for process: PulseProcess) -> String {
    guard process.identity == identity else { return "" }
    let scope =
      process.members.isEmpty
      ? process.category.rawValue : "App total including \(process.helpers) helpers"
    let cpu = process.cpu.map { String(format: "%.1f%%", $0) } ?? "unavailable"
    let power = process.power.map { String(format: "%.1f%%", $0) } ?? "unavailable"
    let details = [
      "\(process.name) · \(scope)",
      "Memory \(PulseFormat.memory(process.bytes, pending: process.memoryPending)) · CPU \(cpu) · power share \(power)",
      "Power score \(process.scoreText)",
      process.explanation, process.activitySummary, process.recommendation, origin.explanation,
      agent.map { "Matching launch agent " + $0.description },
      assertions.map { "Keeping awake " + $0.description },
      "PID \(identity.pid) · \(owner) · sampled \(sampledAt.formatted())",
      started.map { "Started \($0.formatted())" },
      threads.map { "\($0) threads" },
      "Disk read \(read) · written \(written)",
      parents.isEmpty ? nil : "Parent chain " + parents.map(\.label).joined(separator: " ← "),
      "\(children.count) visible children",
      files.map { "\($0.count) open files" },
    ]
    return details.compactMap { $0 }.joined(separator: "\n")
  }
}
