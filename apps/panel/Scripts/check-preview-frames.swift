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

guard CommandLine.arguments.count == 2 else {
  print("Usage: swift check-preview-frames.swift frames.csv")
  exit(2)
}
let file = URL(fileURLWithPath: CommandLine.arguments[1])
let keys = ["Display", "Scenario", "Version", "Trial", "Gesture"]
let measures = [
  "Page at start", "Page expected", "Elapsed ms", "Title match", "Left white %", "Right white %",
]
let fields = keys + measures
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
  let blank = captures.filter { $0.whiteFrames > 0 }.count
  let unsettled = captures.filter { $0.last != $0.target }.count
  print(
    "\(display) — \(captures.count) turns, \(wrong) with flicker, "
      + "\(blank) with white pages, \(unsettled) with a wrong final label.")
  if wrong + blank + unsettled > 0 { failed = true }
}
exit(failed ? 1 : 0)
