import CryptoKit
import Darwin
import Foundation

enum MoleInstaller {
  enum Failure: LocalizedError {
    case download, checksum, package, occupied

    var errorDescription: String? {
      switch self {
      case .download: "Couldn’t download Mole from GitHub. Check your connection and try again."
      case .checksum: "The Mole download didn’t match its verified checksum. Nothing was installed."
      case .package: "Couldn’t unpack the Mole CLI. Try installing again."
      case .occupied: "Panel found an existing Mole folder and left it unchanged."
      }
    }
  }

  static let executableURL = URL.applicationSupportDirectory
    .appending(path: "app.vezham.panel/Mole/mole", directoryHint: .notDirectory)

  private static let release = "1.77.0"
  // vx-bot/NOTE: Pin the upstream source archive to Homebrew/core's Mole formula.
  // Never obtain the checksum from the same download as the scripts.
  private static let checksum = "c930163dd266ba2f9d368ec287237d48eba7fb37b56102e72c2e7861bcdbcee5"

  static func install() async throws {
    try await install(in: executableURL.deletingLastPathComponent())
  }

  @concurrent static func install(in directory: URL) async throws {
    let config = URLSessionConfiguration.ephemeral
    config.timeoutIntervalForRequest = 30
    config.timeoutIntervalForResource = 120
    let session = URLSession(configuration: config)
    defer { session.invalidateAndCancel() }
    guard
      let source = URL(string: "https://codeload.github.com/tw93/Mole/tar.gz/refs/tags/V\(release)")
    else {
      throw Failure.download
    }
    let (bytes, response) = try await session.bytes(from: source)
    let limit = 16 * 1024 * 1024
    guard let http = response as? HTTPURLResponse, http.statusCode == 200,
      http.url == source, response.expectedContentLength <= limit
    else { throw Failure.download }
    var archive = Data()
    for try await byte in bytes {
      guard archive.count < limit else { throw Failure.download }
      archive.append(byte)
    }
    try install(archive: archive, checksum: checksum, in: directory)
  }

  static func install(archive: Data, checksum: String, in directory: URL) throws {
    try Task.checkCancellation()
    let digest = SHA256.hash(data: archive).map { String(format: "%02x", $0) }.joined()
    guard digest == checksum else { throw Failure.checksum }

    let files = FileManager.default
    let parent = directory.deletingLastPathComponent()
    let staging = parent.appending(path: ".mole-\(UUID().uuidString)", directoryHint: .isDirectory)
    try files.createDirectory(at: parent, withIntermediateDirectories: true)
    guard
      try files.attributesOfItem(atPath: parent.path)[.type] as? FileAttributeType == .typeDirectory
    else { throw Failure.occupied }
    try files.createDirectory(
      at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer { try? files.removeItem(at: staging) }
    let source = staging.appending(path: "source.tar.gz")
    try archive.write(to: source, options: .withoutOverwriting)

    // vx-bot/NOTE: The upstream launcher resolves its own lib directory. Clean
    // and history need only these scripts, with no install.sh or shell setup.
    let root = "Mole-\(release)"
    let scripts = ["mole", "bin/clean.sh", "bin/history.sh"]
    let contents = scripts + ["lib", "LICENSE"]
    let tar = Process()
    tar.executableURL = URL(filePath: "/usr/bin/tar")
    tar.environment = ["PATH": "/usr/bin:/bin"]
    tar.arguments = ["-xzf", source.path, "-C", staging.path] + contents.map { "\(root)/\($0)" }
    tar.standardInput = FileHandle.nullDevice
    tar.standardError = FileHandle.nullDevice
    try tar.run()
    tar.waitUntilExit()
    let payload = staging.appending(path: root, directoryHint: .isDirectory)
    guard tar.terminationStatus == 0,
      scripts.allSatisfy({ files.isExecutableFile(atPath: payload.appending(path: $0).path) }),
      files.isReadableFile(atPath: payload.appending(path: "lib/core/common.sh").path)
    else { throw Failure.package }

    try Task.checkCancellation()
    if renamex_np(payload.path, directory.path, UInt32(RENAME_EXCL)) == 0 { return }
    guard errno == EEXIST else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }

    // vx-bot/NOTE: Restore a deleted launcher only when the installed scripts
    // still match. An exclusive link leaves any existing file untouched.
    let attributes = try files.attributesOfItem(atPath: directory.path)
    guard attributes[.type] as? FileAttributeType == .typeDirectory,
      ["LICENSE", "bin", "lib"].allSatisfy({
        files.contentsEqual(
          atPath: payload.appending(path: $0).path, andPath: directory.appending(path: $0).path)
      }),
      link(payload.appending(path: "mole").path, directory.appending(path: "mole").path) == 0
    else { throw Failure.occupied }
  }
}
