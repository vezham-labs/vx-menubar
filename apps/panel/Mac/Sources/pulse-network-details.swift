import SwiftUI

@MainActor
final class PulseSpeedTest: ObservableObject {
  enum State: Equatable {
    case ready, running, cancelled, failed
    case complete(PulseSpeedResult)
  }

  @Published private(set) var state = State.ready
  private(set) var job: Task<Void, Never>?

  deinit { job?.cancel() }

  func start(
    run: @escaping @Sendable () async throws -> Data = {
      try await PulseNetworkCommand.quality.read()
    }
  ) {
    guard job == nil else { return }
    state = .running
    job = Task { [weak self] in
      let result: State
      do {
        try Task.checkCancellation()
        result = .complete(try PulseSpeedResult(await run()))
      } catch {
        result = .failed
      }
      guard !Task.isCancelled else { return }
      self?.job = nil
      self?.state = result
    }
  }

  func cancel() {
    guard let job else { return }
    job.cancel()
    self.job = nil
    state = .cancelled
  }
}

struct PulseNetworkDetails: View {
  let colors: NetworkColors
  @State private var showTest = false
  @State private var window = PulseNetworkHistory.Window.live
  @State private var history = PulseNetworkHistory()
  @State private var failed = false
  @State private var retry = 0
  @StateObject private var test = PulseSpeedTest()

  var body: some View {
    VStack(spacing: 10) {
      Picker("Network", selection: $showTest) {
        Text("Network by App").tag(false)
        Text("Speed Test").tag(true)
      }.pickerStyle(.segmented).labelsHidden()
      if showTest {
        speedTest
          .onDisappear { test.cancel() }
          .onReceive(
            NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)
          ) { _ in
            test.cancel()
          }
      } else {
        byApp.task(id: retry) { await observe() }
      }
    }
    .padding(12)
    .frame(maxWidth: .infinity)
    .panelGlass(in: RoundedRectangle(cornerRadius: 21), interactive: false)
  }

  private func observe() async {
    var samples = PulseNetworkHistory()
    history = samples
    failed = false
    do {
      while !Task.isCancelled {
        let start = ContinuousClock.now
        let rows = try await Self.counters()
        try Task.checkCancellation()
        samples.append(rows)
        history = samples
        try await Task.sleep(until: start + .seconds(1), clock: .continuous)
      }
    } catch {
      if !Task.isCancelled { failed = true }
    }
  }

  @concurrent private static func counters() async throws -> [Int32: PulseNetworkCounter] {
    try PulseNetworkCounter.parse(await PulseNetworkCommand.counters.read())
  }

  private func header(_ name: String, icon: String, color: Color) -> some View {
    HStack(spacing: 2) {
      Image(systemName: icon).foregroundStyle(color).accessibilityHidden(true)
      Text(name)
    }.frame(width: 78, alignment: .trailing)
  }

  private var byApp: some View {
    let rows = history.rows(in: window)
    return VStack(spacing: 8) {
      HStack {
        Text("App").frame(maxWidth: .infinity, alignment: .leading)
        header("Download", icon: "arrow.down", color: colors.download.color)
        header("Upload", icon: "arrow.up", color: colors.upload.color)
      }.font(.caption.weight(.medium)).foregroundStyle(.secondary)
      Group {
        if failed {
          VStack {
            Text("Couldn’t read network activity.")
            Button("Try Again") { retry += 1 }.buttonStyle(.glass)
          }
        } else if !history.ready {
          HStack {
            ProgressView().controlSize(.small)
            Text("Measuring traffic…")
          }
        } else if rows.isEmpty {
          Text("No network activity in this interval.").foregroundStyle(.secondary)
        } else {
          ScrollView {
            LazyVStack(spacing: 6) {
              ForEach(rows) { row in
                HStack {
                  HStack(spacing: 4) {
                    TrafficIcon(url: row.id.url).frame(width: 15, height: 15)
                    Text(row.id.name)
                  }
                  .frame(maxWidth: .infinity, alignment: .leading).help(row.id.name)
                  Text(row.rate.downloadText).monospacedDigit().frame(
                    width: 78, alignment: .trailing)
                  Text(row.rate.uploadText).monospacedDigit().frame(width: 78, alignment: .trailing)
                }
                .lineLimit(1).truncationMode(.tail)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(row.id.name)
                .accessibilityValue(
                  "Download \(row.rate.downloadText), upload \(row.rate.uploadText)")
              }
            }
          }
        }
      }.frame(height: 104)
      Picker("Time range", selection: $window) {
        ForEach(PulseNetworkHistory.Window.allCases, id: \.self) { span in
          Text(span.title).tag(span)
        }
      }.pickerStyle(.segmented).labelsHidden().controlSize(.small)
      Text("Rates cover external interfaces. Averages start when you open this view.")
        .font(.caption).foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }.font(.callout)
  }

  private var speedTest: some View {
    let result: PulseSpeedResult? = if case .complete(let value) = test.state { value } else { nil }
    return VStack(spacing: 10) {
      Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 9) {
        GridRow {
          metric(
            "Download", result?.download, "Mbps", icon: "arrow.down", color: colors.download.color)
          metric("Upload", result?.upload, "Mbps", icon: "arrow.up", color: colors.upload.color)
        }
        GridRow {
          metric("Latency", result?.idle, "ms", icon: "timer")
          metric("Under load", result?.loaded, "ms", icon: "speedometer")
        }
      }
      if test.state == .running {
        HStack(spacing: 10) {
          ProgressView().controlSize(.small)
          Text("Testing…")
          Spacer()
          Button("Cancel", action: test.cancel).buttonStyle(.glass)
        }
      } else {
        if test.state == .failed {
          Text("Test failed. Check your connection and try again.").foregroundStyle(.secondary)
        } else if test.state == .cancelled {
          Text("Test cancelled.").foregroundStyle(.secondary)
        }
        Text(
          "Apple’s networkQuality sends and receives test data for up to 20 seconds. This can use significant data and slow other traffic."
        )
        .font(.caption).foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
        Button(result == nil ? "Start Test" : "Test Again") { test.start() }
          .buttonStyle(.glassProminent)
      }
    }.font(.callout)
  }

  private func metric(
    _ title: String, _ reading: Double?, _ unit: String, icon: String, color: Color = .secondary
  ) -> some View {
    VStack(alignment: .leading, spacing: 3) {
      HStack(spacing: 4) {
        Image(systemName: icon).foregroundStyle(color).accessibilityHidden(true)
        Text(title).foregroundStyle(.secondary)
      }.font(.caption)
      Text(
        reading.map { $0.formatted(.number.precision(.fractionLength(0...1))) + " " + unit } ?? "—"
      )
      .font(.system(size: 17, weight: .semibold, design: .rounded)).monospacedDigit()
      .lineLimit(1).minimumScaleFactor(0.75)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .accessibilityElement(children: .combine)
  }
}

private struct TrafficIcon: View {
  let url: URL?
  @State private var image: NSImage?

  var body: some View {
    Group {
      if let image {
        Image(nsImage: image).resizable().scaledToFit()
      } else {
        Image(systemName: "gearshape").foregroundStyle(.secondary)
      }
    }
    .task(id: url) {
      image = url.map { NSWorkspace.shared.icon(forFile: $0.path) }
    }
  }
}
