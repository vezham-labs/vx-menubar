import Foundation
import TabularData

struct PageColors: Equatable {
  let left: Double
  let right: Double

  // The fixture's right page is brighter. A threshold alone accepts
  // duplicated pages and swapped sides.
  var ordered: Bool { (5...22).contains(right - left) }
}

struct Measurements: Equatable {
  let page: Int
  let leftWhite: Double
  let rightWhite: Double
  let colors: PageColors?
  let lower: PageColors?
  let titlePixels: [UInt8]?
}

struct GapDiagnostics {
  var missingTicks = 0
  var offCadence = 0
  var matching = 0
  var differing = 0

  mutating func record(interval: Double, rate: Double) {
    // vx-bot/NOTE: Count nominal refreshes only when the interval fits
    // the requested cadence. An irregular interval still fails verification.
    let period = 1000 / rate
    let periods = (interval / period).rounded()
    guard let count = Int(exactly: periods), count >= 2,
      abs(interval - periods * period) <= 0.25, count - 1 <= Int.max - missingTicks
    else {
      offCadence += 1
      return
    }
    missingTicks += count - 1
  }

  mutating func compare(_ previous: Measurements, _ current: Measurements) {
    if previous == current {
      matching += 1
    } else {
      differing += 1
    }
  }
}

// Check an annotated capture offline. Each undo leg has its own trial or gesture.
struct Turn {
  let start: Int
  let target: Int
  var frameCount = 0
  var last: Int?
  var reached = false
  var elapsed = -1.0
  var lastUpdate = -1.0
  var cadenceDrift = 0.0
  var cadenceShortfall = false
  var lastMeasurements: Measurements?
  var longestGapSinceImage = 0.0
  var longestCounterGap = 0.0
  var counterErrors = 0
  var mismatches = 0
  var whiteFrames = 0
  var spreadTime: Double?
  var lastOriginTime: Double?
  var spreadChangeInterval: Double?
  var gapAtSpreadChange = false
  var idleSinceImage = false
  var idleAtSpreadChange = false
  var labelTime: Double?
  var stale = 0
  var ahead = 0
  var mixed = 0
  var split = 0
  var wrongSides = 0

  // The generated PDF alternates dark and light spreads, starting with a dark 2–3.
  mutating func checkSpread(
    _ colors: PageColors, lower: PageColors?, page: Int, time: Double
  ) -> Bool {
    // Averaging over both rows can make a partially repainted spread look
    // complete. Count it separately from a wrong counter on an intact page.
    if let lower,
      (colors.left >= 128) != (lower.left >= 128)
        || (colors.right >= 128) != (lower.right >= 128)
    {
      split += 1
      return false
    }
    let light = (target / 2).isMultiple(of: 2)
    let leftReady = (colors.left >= 128) == light
    let rightReady = (colors.right >= 128) == light
    let correctOrder = colors.ordered && (lower?.ordered ?? true)
    // vx-bot/NOTE: The counter can change before or after the pages.
    // Only bracket the first destination with an adjacent, intact origin.
    if correctOrder, leftReady == rightReady, spreadTime == nil {
      if leftReady {
        spreadTime = time
        if let lastOriginTime, lastOriginTime == elapsed {
          spreadChangeInterval = time - lastOriginTime
          gapAtSpreadChange = longestGapSinceImage > 0
          idleAtSpreadChange = idleSinceImage
        }
      } else {
        lastOriginTime = time
      }
    }
    // vx-bot/NOTE: A stale or early title can also be a sequence error.
    // Count each readable spread once, independently of the error categories.
    if leftReady != rightReady {
      mixed += 1
    } else if !correctOrder {
      wrongSides += 1
    } else if leftReady && page == start {
      stale += 1
    } else if !leftReady && page == target {
      ahead += 1
    }
    return correctOrder && leftReady == rightReady && page != (leftReady ? target : start)
  }

  mutating func observe(_ image: Measurements, time: Double) {
    let page = image.page
    let white = max(image.leftWhite, image.rightWhite) >= 80
    var mismatch = false
    if !white, let colors = image.colors {
      if page == target && labelTime == nil { labelTime = time }
      mismatch = checkSpread(colors, lower: image.lower, page: page, time: time)
      if mismatch { mismatches += 1 }
    }
    // Idle updates have timing but no readable label. Carry a missing
    // interval up to the next image even when the recorder resumes idle.
    if let last, last != page {
      longestCounterGap = max(longestCounterGap, longestGapSinceImage)
    }
    longestGapSinceImage = 0
    idleSinceImage = false
    // vx-bot/NOTE: A stale label can follow a valid sequence. Count each image
    // once even if the same label is also a reversal or an unexpected number.
    let sequenceError = page != target && (page != start || reached)
    if mismatch || sequenceError { counterErrors += 1 }
    if white { whiteFrames += 1 }
    if page == target { reached = true }
    frameCount += 1
    last = page
    elapsed = time
  }
}

func reportIncomplete(_ reason: String) {
  FileHandle.standardError.write(Data("Incomplete capture — \(reason)\n".utf8))
}

func invalid(_ reason: String) -> Never {
  reportIncomplete(reason)
  exit(2)
}

// The generated 28-page fixture uses page labels 10...27 in the recorded runs.
// Each window appearance has its own reference images and distinguishing pixels.
struct TitleCrops {
  struct Crop {
    let width: Int
    let height: Int
    let pixels: [UInt8]

    init(_ file: URL) {
      // The recorder emits a fixed P5 header. Do not trim binary pixel data.
      guard let data = try? Data(contentsOf: file) else {
        invalid("Missing \(file.lastPathComponent)")
      }
      let parts = data.split(separator: 10, maxSplits: 3, omittingEmptySubsequences: false)
      guard parts.count == 4, parts[0].elementsEqual("P5".utf8), parts[2].elementsEqual("255".utf8)
      else { invalid("Bad PGM header in \(file.lastPathComponent)") }
      let size = String(decoding: parts[1], as: UTF8.self).split(separator: " ")
      guard size.count == 2, let w = Int(size[0]), let h = Int(size[1]), w > 0, h > 0,
        parts[3].count / w == h, parts[3].count % w == 0
      else { invalid("Bad PGM dimensions in \(file.lastPathComponent)") }
      width = w
      height = h
      pixels = Array(parts[3])
    }

    func matchesSize(_ other: Crop) -> Bool {
      width == other.width && height == other.height
    }
  }

  struct Appearance {
    let images: [Crop]
    let mask: [Int]

    init(_ images: [Crop]) {
      let mask = images[0].pixels.indices.filter { i in
        var low = UInt8.max
        var high = UInt8.min
        for image in images {
          low = min(low, image.pixels[i])
          high = max(high, image.pixels[i])
        }
        return high - low > 35
      }
      guard mask.count > 20 else { invalid("Title references do not distinguish page numbers") }
      self.images = images
      self.mask = mask
    }

    func error(_ sample: Crop, _ offset: Int) -> Double {
      let reference = images[offset].pixels
      var difference = 0
      for i in mask { difference += abs(Int(sample.pixels[i]) - Int(reference[i])) }
      return Double(difference) / Double(mask.count)
    }
  }

  let folder: URL
  let appearances: [Appearance]
  private var files: Set<String>
  private(set) var counts: [Int]
  static let pages = 10...27

  init(folder: URL) {
    self.folder = folder
    guard let entries = try? FileManager.default.contentsOfDirectory(atPath: folder.path)
    else { invalid("Cannot list title crops") }
    var names = Set(entries.filter { $0.hasSuffix(".pgm") })
    var groups = [Appearance]()
    for prefix in ["ref", "active"] {
      if prefix == "active", !names.contains(where: { $0.hasPrefix("active-") }) { continue }
      let samples = Self.pages.map { n in
        let name = "\(prefix)-\(n).pgm"
        names.remove(name)
        return Crop(folder.appendingPathComponent(name))
      }
      let first = groups.first?.images[0] ?? samples[0]
      guard samples.allSatisfy({ first.matchesSize($0) }) else {
        invalid("Inconsistent reference sizes")
      }
      groups.append(Appearance(samples))
    }
    appearances = groups
    counts = Array(repeating: 0, count: groups.count)
    files = names
    for group in groups {
      for (index, image) in group.images.enumerated() {
        guard match(image)?.page == Self.pages.lowerBound + index else {
          invalid("Ambiguous title references")
        }
      }
    }
  }

  // Rank distinct page numbers, so bright and dim versions of one number
  // cannot compete with each other for the confidence margin.
  private func match(_ sample: Crop) -> (page: Int, group: Int)? {
    var best = Double.infinity
    var second = Double.infinity
    var winner: (Int, Int)?
    for (i, page) in Self.pages.enumerated() {
      let scores = appearances.map { $0.error(sample, i) }
      let group = scores.count == 2 && scores[1] < scores[0] ? 1 : 0
      let score = scores[group]
      if score < best {
        second = best
        best = score
        winner = (page, group)
      } else {
        second = min(second, score)
      }
    }
    return best < 1 && second - best > 1 ? winner : nil
  }

  mutating func read(trial: String, frame: Int, annotated: String?) -> (page: Int, pixels: [UInt8])
  {
    guard let number = Int(trial), number >= 0, String(number) == trial else {
      invalid("Bad trial identifier")
    }
    let name = "\(number)-\(frame).pgm"
    guard files.remove(name) != nil else { invalid("Missing or reused crop \(name)") }
    let sample = Crop(folder.appendingPathComponent(name))
    guard sample.matchesSize(appearances[0].images[0]), let result = match(sample) else {
      invalid("Unrecognized title in \(name)")
    }
    if let annotated, !annotated.isEmpty, Int(annotated) != result.page {
      invalid("Annotated title disagrees with \(name)")
    }
    counts[result.group] += 1
    return (result.page, sample.pixels)
  }

  func report() {
    guard files.isEmpty else { invalid("Title folder contains \(files.count) unused crops") }
    print(
      "Verified \(counts[0]) reference and \(counts.dropFirst().first ?? 0) alternate title matches."
    )
  }
}

var arguments = CommandLine.arguments
var refreshRate: Double?
if arguments.count >= 4, arguments[arguments.count - 2] == "--refresh-hz" {
  guard let hz = Double(arguments.last!), (1...1000).contains(hz) else {
    invalid("Expected a refresh rate between 1 and 1000 Hz")
  }
  refreshRate = hz
  arguments.removeLast(2)
}
let continuous = arguments.last == "--continuous"
if continuous { arguments.removeLast() }
let sequence = arguments.last == "--require-sequence"
let returns = arguments.last == "--require-returns"
let alternating = arguments.last == "--require-alternating"
let fullRun = sequence || returns || alternating
let trials = alternating ? 1..<9 : 0..<16
let args = Array(arguments.dropLast(fullRun ? 1 : 0))
let useCrops = args.count == 5 && args[3] == "--title-crops"
let banded = (args.count == 3 || useCrops) && args[2] == "--check-spread-bands"
let checkSync = banded || ((args.count == 3 || useCrops) && args[2] == "--check-spread-sync")
guard fullRun ? useCrops && checkSync : args.count == 2 || checkSync else {
  print(
    "Usage: swift check-preview-frames.swift frames.csv [--check-spread-sync | --check-spread-bands [--title-crops directory [--require-sequence | --require-returns | --require-alternating] [--continuous]]] [--refresh-hz rate]"
  )
  exit(2)
}
if continuous && (!fullRun || refreshRate == nil) {
  invalid("A continuous recording requires a full fixture and --refresh-hz")
}
if alternating && refreshRate == nil {
  invalid("The alternating fixture requires --refresh-hz after --require-alternating")
}
let file = URL(fileURLWithPath: args[1])
var titles = useCrops ? TitleCrops(folder: URL(fileURLWithPath: args[4])) : nil
let keys = ["Display", "Scenario", "Version", "Trial", "Gesture"]
let measures = [
  "Page at start", "Page expected", "Elapsed ms", "Title match", "Left white %", "Right white %",
]
let colors =
  banded
  ? ["Upper left red mean", "Upper right red mean", "Lower left red mean", "Lower right red mean"]
  : (checkSync ? ["Left red mean", "Right red mean"] : [])
let fields = keys + measures + colors + (refreshRate == nil ? [] : ["Frame status"])
let frames: DataFrame
do {
  frames = try DataFrame(
    contentsOfCSVFile: file, columns: fields,
    types: Dictionary(uniqueKeysWithValues: fields.map { ($0, CSVType.string) }))
} catch {
  invalid(error.localizedDescription)
}
guard !frames.rows.isEmpty, Set(fields).isSubset(of: frames.columns.map(\.name)) else {
  invalid("Missing columns or samples")
}

var turns: [[String]: Turn] = [:]
var largestGap = 0.0
var lastTrial: Int?
var precedingKey: [String]?
var boundaryGaps = 0
var idleCount = 0
var longestInterval = 0.0
var gaps = 0
var diagnostics = GapDiagnostics()
for (index, row) in frames.rows.enumerated() {
  let key = keys.compactMap { row[$0] as? String }
  func number(_ field: String) -> Double? { (row[field] as? String).flatMap(Double.init) }
  func page(_ field: String) -> Int? { (row[field] as? String).flatMap(Int.init) }
  guard key.count == keys.count, !key.contains(""),
    let start = page("Page at start"), let target = page("Page expected"),
    min(start, target) > 0, start != target,
    let ms = number("Elapsed ms"), ms.isFinite, ms >= 0
  else { invalid("Invalid sample at row \(index + 2)") }

  if fullRun {
    guard let trial = Int(key[3]), trials.contains(trial),
      trial == (lastTrial.map { $0 + 1 } ?? trials.lowerBound) || trial == lastTrial,
      trial == lastTrial || ms == 0 || (continuous && lastTrial != nil)
    else { invalid("Out-of-order fixture trial or missing initial timestamp at row \(index + 2)") }
    lastTrial = trial
  }
  var turn = turns[key] ?? Turn(start: start, target: target)
  let boundary = continuous && precedingKey != nil && precedingKey != key
  if boundary, let precedingKey, let previous = turns[precedingKey] {
    // vx-bot/NOTE: The recorder keeps running between swipes. Carry its clock
    // and gap endpoints across that boundary, never the gesture or page state.
    turn.lastUpdate = previous.lastUpdate
    turn.elapsed = previous.elapsed
    turn.cadenceDrift = previous.cadenceDrift
    turn.lastMeasurements = previous.lastMeasurements
  }
  precedingKey = key
  var followsGap = false
  if let refreshRate {
    guard let status = row["Frame status"] as? String,
      turn.start == start, turn.target == target, ms > turn.lastUpdate,
      turn.lastUpdate >= 0 || ms == 0
    else { invalid("Inconsistent refresh timeline at row \(index + 2)") }
    if turn.lastUpdate >= 0 {
      let interval = ms - turn.lastUpdate
      longestInterval = max(longestInterval, interval)
      // Allow submillisecond timestamp jitter, never a second refresh.
      let period = 1000 / refreshRate
      if interval > period + 0.25 {
        turn.cadenceDrift = 0
        gaps += 1
        if boundary { boundaryGaps += 1 }
        diagnostics.record(interval: interval, rate: refreshRate)
        followsGap = true
        turn.longestGapSinceImage = max(turn.longestGapSinceImage, interval)
      } else {
        // vx-bot/NOTE: Small delays can add up to a whole refresh. Early
        // updates can offset jitter but cannot buy credit for a later pause.
        turn.cadenceDrift = max(0, turn.cadenceDrift + interval - period)
        if turn.cadenceDrift + 0.25 >= period { turn.cadenceShortfall = true }
      }
    }
    turn.lastUpdate = ms
    if status == "idle" {
      let pixels = ["Title match", "Left white %", "Right white %"] + colors
      guard turn.frameCount > 0, pixels.allSatisfy({ row[$0] == nil }) else {
        invalid("Idle refresh must follow an image and contain no pixels at row \(index + 2)")
      }
      idleCount += 1
      turn.idleSinceImage = true
      turn.lastMeasurements = nil
      turns[key] = turn
      continue
    }
    guard status == "complete" else { invalid("Invalid frame status at row \(index + 2)") }
  }
  guard let left = number("Left white %"), let right = number("Right white %"),
    (0...100).contains(left), (0...100).contains(right)
  else { invalid("Invalid sample or unrecognized title at row \(index + 2)") }

  let measured = titles?.read(
    trial: key[3], frame: turn.frameCount, annotated: row["Title match"] as? String)
  guard let label = measured?.page ?? page("Title match"), label > 0 else {
    invalid("Unrecognized title at row \(index + 2)")
  }
  guard turn.start == start, turn.target == target, ms > turn.elapsed,
    turn.last != nil || label == start
  else { invalid("Inconsistent turn or missing starting frame at row \(index + 2)") }
  largestGap = max(largestGap, ms - max(0, turn.elapsed))
  func measuredColors(at offset: Int) -> PageColors {
    guard let left = number(colors[offset]), let right = number(colors[offset + 1]),
      (0...255).contains(left), (0...255).contains(right)
    else { invalid("Invalid page colors at row \(index + 2)") }
    return PageColors(left: left, right: right)
  }
  if checkSync && (start < 2 || target < 2 || abs(target - start) != 2) {
    invalid("Expected adjacent two-page spreads at row \(index + 2)")
  }
  let current = Measurements(
    page: label, leftWhite: left, rightWhite: right,
    colors: checkSync ? measuredColors(at: 0) : nil,
    lower: banded ? measuredColors(at: 2) : nil, titlePixels: measured?.pixels)
  if refreshRate != nil {
    if followsGap, let previous = turn.lastMeasurements {
      diagnostics.compare(previous, current)
    }
    turn.lastMeasurements = current
  }
  let firstIssuePending = turn.counterErrors == 0
  turn.observe(current, time: ms)
  if firstIssuePending && turn.counterErrors > 0 {
    let time = ms.formatted(.number.precision(.fractionLength(2)))
    print(
      "\(key[0]) trial \(key[3]) — first counter issue at \(time) ms, "
        + "image \(turn.frameCount - 1) (zero-based), label \(label).")
  }
  turns[key] = turn
}

// A stopped recorder can leave a clean prefix. Validate the whole
// ordered fixture and keep the display, version and gesture fixed.
if fullRun {
  guard turns.count == trials.count,
    let first = turns.keys.first(where: { $0[3] == String(trials.lowerBound) })
  else {
    invalid("Expected all \(trials.count) fixture legs in one recording")
  }
  let pairs = [(22, 24), (23, 25), (24, 22), (25, 23)]
  for trial in trials {
    var key = first
    key[3] = String(trial)
    let expected: (Int, Int)
    if alternating {
      key[1] = ["next", "previous", "down", "up"][(trial - 1) % 4]
      key[4] = "turn"
      expected = trial.isMultiple(of: 2) ? (24, 22) : (22, 24)
    } else if returns {
      let (origin, destination) = pairs[(trial / 2) % pairs.count]
      let outward = trial.isMultiple(of: 2)
      expected = outward ? (origin, destination) : (destination, origin)
      // The isolated Preview stream labels every leg native. The
      // composite stream also identifies how each gesture was undone.
      if first[1] != "native" {
        key[1] = outward ? "undo" : (trial < 8 ? "reversal" : "cancellation")
      }
    } else {
      let start = trial < 8 ? 10 + 2 * trial : 27 - 2 * (trial - 8)
      expected = (start, start + (trial < 8 ? 2 : -2))
    }
    guard let turn = turns[key], (turn.start, turn.target) == expected, turn.frameCount >= 2
    else { invalid("Missing or incorrect fixture turn \(trial)") }
    // vx-bot/NOTE: Ending on the first correct image can hide a return to the old
    // counter. Require a further 200 ms of measured updates, including genuine idle ticks.
    if alternating, let label = turn.labelTime, let spread = turn.spreadTime,
      turn.lastUpdate - max(label, spread) < 200
    {
      invalid("Fixture turn \(trial) ended before the destination settled for 200 ms")
    }
  }
}

titles?.report()
let groups = Dictionary(grouping: turns, by: { $0.key[0] })
let gap = largestGap.formatted(.number.precision(.fractionLength(1)))
if let refreshRate {
  if continuous { print("Continuous recording — gaps between trials: \(boundaryGaps).") }
  print("Checked update intervals against \(refreshRate.formatted()) Hz.")
  let interval = longestInterval.formatted(.number.precision(.fractionLength(2)))
  print("\(idleCount) idle refreshes. Longest update interval \(interval) ms. Gaps: \(gaps).")
}
print(
  "\(frames.rows.count - idleCount) samples in \(turns.count) turns. Longest image interval \(gap) ms."
)
var failed = false
for display in groups.keys.sorted() {
  let captures = groups[display, default: []].map(\.value)
  let wrong = captures.filter { $0.counterErrors > 0 }.count
  let wrongFrames = captures.reduce(0) { $0 + $1.counterErrors }
  let blankFrames = captures.reduce(0) { $0 + $1.whiteFrames }
  let blank = captures.filter { $0.whiteFrames > 0 }.count
  let unsettled = captures.filter { $0.last != $0.target }.count
  print(
    "\(display) — \(captures.count) turns, \(wrong) with counter issues, "
      + "\(blank) with white pages, \(unsettled) with a wrong final label.")
  print("Images with counter issues \(wrongFrames), white frames \(blankFrames).")
  if refreshRate != nil {
    let counterGaps = captures.map(\.longestCounterGap).filter { $0 > 0 }
    print("Turns with a gap between images showing different counters — \(counterGaps.count).")
    if let longest = counterGaps.max() {
      let ms = longest.formatted(.number.precision(.fractionLength(2)))
      print("Longest gap between updates during a counter change — \(ms) ms.")
    }
    if checkSync {
      let intervals = captures.compactMap(\.spreadChangeInterval)
      let missing = captures.filter { $0.gapAtSpreadChange }.count
      // vx-bot/NOTE: An idle update reports no change but supplies no pixels.
      // A missing refresh takes precedence over an idle update in the same interval.
      let idleOnly = captures.filter { $0.idleAtSpreadChange && !$0.gapAtSpreadChange }.count
      let consecutive = intervals.count - missing - idleOnly
      let longest = intervals.max()?.formatted(.number.precision(.fractionLength(2)))
      print(
        "First spread changes measured \(intervals.count)/\(captures.count), "
          + "\(missing) with a refresh gap. Longest image interval at change "
          + (longest.map { "\($0) ms." } ?? "unavailable."))
      print(
        "First spread changes with consecutive images within the requested interval — \(consecutive). "
          + "With intervening idle updates and no refresh gap — \(idleOnly).")
    }
  }
  if wrong + blank + unsettled > 0 { failed = true }
  if checkSync {
    let mismatched = captures.filter { $0.mismatches > 0 }
    let mismatchFrames = mismatched.reduce(0) { $0 + $1.mismatches }
    print(
      "\(display) — counter and spread disagree in \(mismatchFrames) images across "
        + "\(mismatched.count) turns.")
    let stale = captures.filter { $0.stale > 0 }
    let ahead = captures.filter { $0.ahead > 0 }.count
    let mixed = captures.filter { $0.mixed > 0 }.count
    let wrongSides = captures.filter { $0.wrongSides > 0 }.count
    let delays = captures.compactMap { turn -> Double? in
      guard let spread = turn.spreadTime, let label = turn.labelTime else { return nil }
      return label - spread
    }.sorted()
    let missed = captures.count - delays.count
    print(
      "\(display) — \(stale.count) turns with a stale label (\(stale.reduce(0) { $0 + $1.stale }) frames), "
        + "\(ahead) with an early label, \(mixed) with mixed pages, "
        + "\(wrongSides) with unexpected page colors, \(missed) missing a destination."
    )
    if let maximum = delays.last {
      let median = (delays[(delays.count - 1) / 2] + delays[delays.count / 2]) / 2
      let format = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(1))
      print(
        "Observed label lag in ms — median \(median.formatted(format)), max \(maximum.formatted(format))."
      )
    }
    if banded {
      let split = captures.filter { $0.split > 0 }
      let images = split.reduce(0) { $0 + $1.split }
      print(
        "Upper and lower page samples disagree in \(images) images across \(split.count) turns.")
      if !split.isEmpty { failed = true }
    }
    if stale.count + ahead + mixed + wrongSides + missed > 0 { failed = true }
  }
}
if gaps > 0 {
  let idleEndpoints = gaps - diagnostics.matching - diagnostics.differing
  print(
    "Missing nominal refreshes in aligned gaps — \(diagnostics.missingTicks). "
      + "Gaps outside the requested cadence — \(diagnostics.offCadence).")
  print(
    "Measurements at gap endpoints — \(diagnostics.matching) matching, "
      + "\(diagnostics.differing) differing, \(idleEndpoints) with an idle endpoint. "
      + "Matching measurements cannot rule out changes during a gap.")
  reportIncomplete("Refresh timeline has \(gaps) gaps")
}
let shortfalls = turns.values.filter { $0.cadenceShortfall }.count
if shortfalls > 0 {
  reportIncomplete("Cumulative timing drift reached a nominal refresh in \(shortfalls) turn(s)")
}
// A missed refresh leaves part of the turn unknown. It cannot undo a visible failure.
if failed { exit(1) }
if gaps > 0 || shortfalls > 0 { exit(2) }
