import Foundation

struct MoleReport: Sendable {
  struct Summary: Equatable, Sendable {
    let space: String
    let items: String?
    let empty: Bool

    static let nothing = Summary(space: "0 B", items: nil, empty: true)
  }

  private(set) var lines = [String]()
  private(set) var truncated = false

  mutating func append(_ raw: String) {
    let text = Self.plainText(raw)
    guard !text.isEmpty else { return }
    if lines.count == 500 {
      truncated = true
      lines.removeFirst()
    }
    lines.append(text)
  }

  static func plainText(_ raw: String) -> String {
    let text = raw.replacingOccurrences(
      of: "\u{1b}\\[[0-?]*[ -/]*[@-~]", with: "", options: .regularExpression)
    let line = text.components(separatedBy: .controlCharacters).joined(separator: " ")
      .trimmingCharacters(in: .whitespacesAndNewlines)
    return line.count > 600 ? String(line.prefix(599)) + "…" : line
  }

  // vx-bot/NOTE: Mole also prints a partial total when interrupted. Only
  // accept a closed, successful summary for the operation we launched.
  func summary(for operation: MoleProcess.Operation) -> Summary? {
    guard operation == .preview || operation == .clean else { return nil }
    let preview = operation == .preview
    let heading = preview ? "Dry run complete - no changes made" : "Cleanup complete"
    let dividers = lines.indices.filter { i in
      lines[i].count >= 5 && lines[i].allSatisfy { $0 == "=" }
    }
    guard let end = dividers.last, let start = dividers.dropLast().last,
      end > start + 2, lines[start + 1] == heading
    else { return nil }
    let detail = lines[start + 2]
    if preview {
      if detail == "No significant reclaimable space detected, system already clean."
        || detail == "No additional reclaimable space detected."
      {
        return .nothing
      }
    } else {
      if detail == "System was already clean; no additional space freed."
        || detail == "No additional space freed."
      {
        return .nothing
      }
    }
    let prefix = preview ? "Potential space: " : "Removed: "
    guard detail.hasPrefix(prefix) else { return nil }
    let parts = String(detail.dropFirst(prefix.count)).components(separatedBy: " · ")
    guard parts.count <= 2 else { return nil }
    let items = parts.count == 2 ? parts[1] : nil
    if let items, items.wholeMatch(of: /[1-9][0-9]* items?/) == nil { return nil }
    if !preview, parts[0] == "Partially measured" {
      return Summary(space: parts[0], items: items, empty: false)
    }
    guard let size = parts[0].wholeMatch(of: /([0-9]+(?:\.[0-9]+)?) ?([KMGT]?B)(\+?)/),
      let amount = Double(size.1), amount.isFinite
    else { return nil }
    if amount == 0 && items == nil && size.3.isEmpty { return .nothing }
    return Summary(space: "\(size.1) \(size.2)\(size.3)", items: items, empty: false)
  }
}

extension MoleReport {
  // vx-bot/NOTE: This is a display-only copy of the file Mole reports.
  // Never open a path from its output or turn a listed path into a command.
  @concurrent func previewFiles(
    since start: Date, home: URL = FileManager.default.homeDirectoryForCurrentUser
  ) async -> [String] {
    let path = home.appendingPathComponent(".config/mole/clean-list.txt").path
    guard lines.contains("Detailed file list: \(path)") else { return [] }
    let fd = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
    guard fd >= 0 else { return [] }
    let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    defer { try? file.close() }
    var info = stat()
    let limit = 4 * 1024 * 1024
    guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG, info.st_uid == getuid(),
      info.st_mtimespec.tv_sec >= Int(start.timeIntervalSince1970), info.st_size <= limit,
      let data = try? file.read(upToCount: limit + 1), data.count == info.st_size,
      let text = String(data: data, encoding: .utf8), text.hasPrefix("# Mole Cleanup Preview - ")
    else { return [] }
    var files = [String]()
    for line in text.split(separator: "\n") {
      guard !Task.isCancelled else { return [] }
      guard !line.hasPrefix("#") && !line.hasPrefix("===") else { continue }
      if files.count == 2_000 {
        files.append("Showing the first 2,000 entries.")
        break
      }
      files.append(
        Self.plainText(String(line)).replacingOccurrences(of: home.path + "/", with: "~/"))
    }
    return files
  }
}
