import Foundation
import TabularData

// Check an annotated capture offline. Each undo leg has its own trial or gesture.
struct Turn {
  let start: Int
  let target: Int
  var last: Int?
  var reached = false
  var elapsed = -1.0
  var counterErrors = 0
  var whiteFrames = 0
  var spreadTime: Double?
  var labelTime: Double?
  var stale = 0
  var ahead = 0
  var mixed = 0
  var wrongSides = 0

  // The generated PDF alternates dark and light spreads, starting with a dark 2–3.
  mutating func checkSpread(left: Double, right: Double, page: Int, time: Double) {
    let light = (target / 2).isMultiple(of: 2)
    let leftReady = (left >= 128) == light
    let rightReady = (right >= 128) == light
    // Each right page in the generated test PDF has a brighter red channel.
    // The 128 threshold alone accepts duplicated pages and swapped sides.
    let correctOrder = (5...22).contains(right - left)
    if leftReady && rightReady && correctOrder && spreadTime == nil { spreadTime = time }
    if page == target && labelTime == nil { labelTime = time }
    if leftReady != rightReady {
      mixed += 1
    } else if !correctOrder {
      wrongSides += 1
    } else if leftReady && page == start {
      stale += 1
    } else if !leftReady && page == target {
      ahead += 1
    }
  }

  mutating func observe(page: Int, white: Bool, time: Double) {
    if page != target && (page != start || reached) { counterErrors += 1 }
    if white { whiteFrames += 1 }
    if page == target { reached = true }
    last = page
    elapsed = time
  }
}

func invalid(_ reason: String) -> Never {
  FileHandle.standardError.write(Data("Incomplete capture — \(reason)\n".utf8))
  exit(2)
}

let args = CommandLine.arguments
let checkSync = args.count == 3 && args[2] == "--check-spread-sync"
guard args.count == 2 || checkSync else {
  print("Usage: swift check-preview-frames.swift frames.csv [--check-spread-sync]")
  exit(2)
}
let file = URL(fileURLWithPath: CommandLine.arguments[1])
let keys = ["Display", "Scenario", "Version", "Trial", "Gesture"]
let measures = [
  "Page at start", "Page expected", "Elapsed ms", "Title match", "Left white %", "Right white %",
]
let fields = keys + measures + (checkSync ? ["Left red mean", "Right red mean"] : [])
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
for (index, row) in frames.rows.enumerated() {
  let key = keys.compactMap { row[$0] as? String }
  func number(_ field: String) -> Double? { (row[field] as? String).flatMap(Double.init) }
  func page(_ field: String) -> Int? { (row[field] as? String).flatMap(Int.init) }
  guard key.count == keys.count, !key.contains(""),
    let start = page("Page at start"), let target = page("Page expected"),
    let label = page("Title match"), min(start, target, label) > 0, start != target,
    let ms = number("Elapsed ms"), ms.isFinite, ms >= 0,
    let left = number("Left white %"), let right = number("Right white %"),
    (0...100).contains(left), (0...100).contains(right)
  else { invalid("Invalid sample or unrecognized title at row \(index + 2)") }

  var turn = turns[key] ?? Turn(start: start, target: target)
  guard turn.start == start, turn.target == target, ms > turn.elapsed,
    turn.last != nil || label == start
  else { invalid("Inconsistent turn or missing starting frame at row \(index + 2)") }
  largestGap = max(largestGap, ms - max(0, turn.elapsed))
  if checkSync {
    guard start >= 2, target >= 2, abs(target - start) == 2,
      let leftRed = number("Left red mean"), let rightRed = number("Right red mean"),
      (0...255).contains(leftRed), (0...255).contains(rightRed)
    else { invalid("Expected adjacent two-page spreads and RGB measurements at row \(index + 2)") }
    if max(left, right) < 80 {
      turn.checkSpread(left: leftRed, right: rightRed, page: label, time: ms)
    }
  }
  turn.observe(page: label, white: max(left, right) >= 80, time: ms)
  turns[key] = turn
}

let groups = Dictionary(grouping: turns, by: { $0.key[0] })
let gap = largestGap.formatted(.number.precision(.fractionLength(1)))
print("\(frames.rows.count) samples in \(turns.count) turns. Longest gap \(gap) ms.")
var failed = false
for display in groups.keys.sorted() {
  let captures = groups[display, default: []].map(\.value)
  let wrong = captures.filter { $0.counterErrors > 0 }.count
  let wrongFrames = captures.reduce(0) { $0 + $1.counterErrors }
  let blankFrames = captures.reduce(0) { $0 + $1.whiteFrames }
  let blank = captures.filter { $0.whiteFrames > 0 }.count
  let unsettled = captures.filter { $0.last != $0.target }.count
  print(
    "\(display) — \(captures.count) turns, \(wrong) with flicker, "
      + "\(blank) with white pages, \(unsettled) with a wrong final label.")
  print("Incorrect counter frames \(wrongFrames), white frames \(blankFrames).")
  if wrong + blank + unsettled > 0 { failed = true }
  if checkSync {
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
    if stale.count + ahead + mixed + wrongSides + missed > 0 { failed = true }
  }
}
exit(failed ? 1 : 0)
