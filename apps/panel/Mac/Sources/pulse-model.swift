import Combine
import Foundation

@MainActor
final class PulseModel: ObservableObject {
  @Published private(set) var frame: PulseFrame?
  @Published private(set) var error: String?
  private(set) var history = PulseHistory()
  private(set) var job: Task<Void, Never>?
  private(set) var draining: Task<Void, Never>?
  private(set) var isPresented = false
  private var session = UUID()
  private var health: (label: String, recorded: ContinuousClock.Instant)?

  // vx-bot/NOTE: Reuse only the short health label. The main menu never starts a Mole watch.
  func recentHealth(at now: ContinuousClock.Instant = .now) -> String? {
    guard let health, health.recorded.duration(to: now) < .seconds(60) else { return nil }
    return health.label
  }
  let tools = PulseTools()

  private let locate: () -> MoleInstallation?
  private let run: CleanModel.Runner
  private let read: (@Sendable (String) async -> PulseFrame?)?

  init(
    locate: @escaping () -> MoleInstallation? = MoleInstallation.find,
    run: @escaping CleanModel.Runner = MoleProcess.run,
    read: (@Sendable (String) async -> PulseFrame?)? = nil
  ) {
    self.locate = locate
    self.run = run
    self.read = read
  }

  func start() {
    isPresented = true
    guard job == nil else { return }
    health = nil
    guard let cli = locate() else {
      error = "Install Mole CLI on this Mac to see live readings."
      return
    }
    error = nil
    frame = nil
    history = PulseHistory()
    let token = UUID()
    session = token
    let previous = draining
    draining = nil
    job = Task { [weak self, run, read] in
      await previous?.value
      guard !Task.isCancelled else { return }
      let sampler = PulseSampler()
      let collect: @Sendable (String) async -> PulseFrame? =
        read ?? { line in await sampler.read(line) }
      let (lines, output) = AsyncStream<String>.makeStream(bufferingPolicy: .bufferingNewest(2))
      let worker = Task {
        defer { output.finish() }
        return try await run(cli.url, .status) { output.yield($0) }
      }
      let timeout = Task { [weak self] in
        while !Task.isCancelled {
          try await Task.sleep(for: .seconds(20))
          guard self?.session == token else { return }
          if let last = self?.lastSample, last.duration(to: .now) < .seconds(20) { continue }
          self?.health = nil
          self?.error = "Mole stopped updating. Try again."
          worker.cancel()
          return
        }
      }
      await withTaskCancellationHandler {
        for await line in lines {
          guard let sample = await collect(line) else { continue }
          guard let self, self.session == token, !Task.isCancelled, self.error == nil else { break }
          self.lastSample = .now
          self.health = sample.snapshot.tileStatus.map { ($0, .now) }
          self.history.append(sample)
          self.frame = sample
        }
        timeout.cancel()
        worker.cancel()
        _ = try? await worker.value
      } onCancel: {
        worker.cancel()
        timeout.cancel()
      }
      guard let self, self.session == token else { return }
      self.job = nil
      self.health = nil
      if self.error == nil {
        self.error = "Couldn’t read live status. Check that Mole CLI supports status --watch."
      }
    }
  }

  private var lastSample: ContinuousClock.Instant?

  func stop() {
    session = UUID()
    isPresented = false
    if let job {
      job.cancel()
      draining = job
      self.job = nil
    }
    lastSample = nil
    frame = nil
    history = PulseHistory()
    error = nil
  }
}
