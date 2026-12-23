import SwiftUI

extension CleanModel.Phase {
  func tileStatus(free: UInt64?) -> String {
    switch self {
    case .idle: free.map { PulseFormat.storage($0) + " free" } ?? "This Mac"
    case .scanning: "Scanning"
    case .cleaning: "Cleaning"
    case .stopping: "Stopping"
    case .reviewed(let summary): summary.empty ? "Up to date" : "Review"
    case .finished: "Finished"
    case .missing: "Get Mole"
    case .installing: "Installing"
    case .failed: "Check status"
    }
  }
}

struct CleanView: View {
  @ObservedObject var clean: CleanModel
  let totals: PulseTotals
  @State private var confirming = false

  var body: some View {
    VStack(spacing: PanelView.spacing) {
      VStack(alignment: .leading, spacing: 12) {
        HStack {
          Label("Clean", systemImage: "sparkles").moduleTitle()
          Spacer()
          Text("This Mac").font(.caption).foregroundStyle(.secondary)
          if canClear && !confirming {
            Button("Clear", action: clean.reset)
              .buttonStyle(.borderless).font(.caption)
              .help("Discard these results in Panel")
          }
        }
        content
      }.panelCard()
      if !clean.busy && !clean.report.lines.isEmpty {
        CleanDetails(report: clean.report, files: clean.files).panelCard()
      }
      if !clean.busy && !confirming && clean.phase != .missing {
        CleanHistory(totals: totals).panelCard()
      }
    }
    .frame(width: 292)
    .task {
      while !Task.isCancelled {
        clean.refreshAvailability()
        try? await Task.sleep(for: .seconds(2))
      }
    }
    .onChange(of: clean.phase) { _, newPhase in
      if case .reviewed = newPhase { return }
      confirming = false
    }
  }

  private var canClear: Bool {
    switch clean.phase {
    case .reviewed, .failed: true
    default: false
    }
  }

  @ViewBuilder private var content: some View {
    switch clean.phase {
    case .idle:
      Text("Check caches, logs and Trash with Mole. Review the results before deleting anything.")
        .supporting()
      scanButton("Scan This Mac")
    case .missing:
      Text(
        "Clean uses Mole CLI to scan this Mac. Panel can download a verified copy from GitHub for your account. No administrator access is needed."
      )
      .supporting()
      if let message = clean.setupMessage {
        Text(message).font(.callout).fixedSize(horizontal: false, vertical: true)
      }
      HStack {
        Button("Install Mole CLI", action: clean.install)
          .buttonStyle(.glassProminent).controlSize(.large)
        Spacer()
        Button("Check Again", action: clean.refreshAvailability).buttonStyle(.glass)
      }
      Link(
        "Manual installation",
        destination: URL(string: "https://github.com/tw93/Mole#installation")!
      )
      .font(.caption)
    case .installing, .scanning, .cleaning, .stopping:
      HStack {
        ProgressView().controlSize(.small)
        Text(progressTitle).font(.headline)
        Spacer()
        Button("Stop", action: clean.stop).buttonStyle(.glass)
          .disabled(clean.phase == .stopping)
      }
      if !clean.activity.isEmpty {
        Text(clean.activity).font(.callout).lineLimit(2)
      }
      Text("You can close Panel and return to Clean to check progress.").supporting()
    case .reviewed(let summary):
      if summary.empty {
        Text("Mole found nothing to remove in the areas it could scan.").supporting()
        scanButton("Scan Again")
      } else {
        amount(summary, label: "Estimated space")
        if confirming {
          CleanConfirmation(clean: clean) { confirming = false }
        } else {
          HStack {
            Button("Scan Again", action: clean.scan).buttonStyle(.glass)
            Spacer()
            Button("Review Cleanup…") { confirming = true }.buttonStyle(.glassProminent)
          }
        }
      }
    case .finished(let summary):
      if summary.empty {
        Text("Mole reported no additional space freed.").supporting()
      } else {
        amount(summary, label: "Removed by Mole")
      }
      Button("Done", action: clean.reset).buttonStyle(.glassProminent)
    case .failed(let message):
      Text(message).supporting()
      scanButton("Scan Again")
    }
  }

  private var progressTitle: String {
    switch clean.phase {
    case .installing: "Installing Mole CLI…"
    case .scanning: "Scanning…"
    case .cleaning: "Cleaning…"
    default: "Stopping…"
    }
  }

  private func scanButton(_ title: String) -> some View {
    Button(title, action: clean.scan).buttonStyle(.glassProminent).controlSize(.large)
  }

  private func amount(_ summary: MoleReport.Summary, label: String) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(summary.space).font(.title.weight(.semibold)).monospacedDigit()
      Text([label, summary.items].compactMap { $0 }.joined(separator: " · ")).supporting()
    }
  }
}

private struct CleanConfirmation: View {
  @ObservedObject var clean: CleanModel
  let cancel: () -> Void
  @State private var confirmation = ""

  var body: some View {
    Text(
      "Mole scans again and permanently deletes files, including Trash unless protected. An active administrator session can include system caches. Results may change."
    )
    .supporting()
    TextField("Type CLEAN to confirm", text: $confirmation)
      .textFieldStyle(.roundedBorder).autocorrectionDisabled()
    HStack {
      Button("Cancel", action: cancel).buttonStyle(.glass)
      Spacer()
      Button("Delete Permanently", role: .destructive) {
        clean.clean(confirmation: confirmation)
        cancel()
      }
      .buttonStyle(.glassProminent).tint(.red)
      .disabled(confirmation != "CLEAN")
    }
  }
}

private struct CleanDetails: View {
  let report: MoleReport
  let files: [String]
  @State private var showReport = false

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      if files.isEmpty {
        Text("Mole report").moduleTitle()
      } else {
        Picker("Cleanup details", selection: $showReport) {
          Text("Files").tag(false)
          Text("Report").tag(true)
        }.pickerStyle(.segmented).labelsHidden()
      }
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 8) {
          if files.isEmpty || showReport {
            if report.truncated { Text("Showing the last 500 lines.").foregroundStyle(.secondary) }
            ForEach(Array(report.lines.enumerated()), id: \.offset) { _, line in
              if line.hasSuffix(
                "System caches need sudo, run sudo -v && mo clean --dry-run for full preview")
              {
                Text("Mole skipped system caches that require administrator access.")
              } else if !line.allSatisfy({ $0 == "=" }) {
                Text(verbatim: line).fixedSize(horizontal: false, vertical: true)
              }
            }
          } else {
            ForEach(Array(files.enumerated()), id: \.offset) { _, file in
              Text(verbatim: file).fixedSize(horizontal: false, vertical: true)
            }
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled).font(.caption)
      }
      .frame(height: 160)
    }
  }
}
