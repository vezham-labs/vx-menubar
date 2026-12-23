import CryptoKit
import Foundation
import Testing

@testable import Panel

@Suite struct MoleInstallerTests {
  private let files = FileManager.default

  private func fixture(_ check: (Data, String, URL) throws -> Void) throws {
    let temp = files.temporaryDirectory.appending(
      path: UUID().uuidString, directoryHint: .isDirectory)
    let source = temp.appending(path: "Mole-1.77.0", directoryHint: .isDirectory)
    try files.createDirectory(
      at: source.appending(path: "lib/core"), withIntermediateDirectories: true)
    defer { try? files.removeItem(at: temp) }
    try files.createDirectory(at: source.appending(path: "bin"), withIntermediateDirectories: false)
    for name in [
      "mole", "bin/clean.sh", "bin/history.sh", "lib/core/common.sh", "LICENSE", "install.sh",
    ] {
      let file = source.appending(path: name)
      try Data("#!/bin/sh\nexit 77\n".utf8).write(to: file)
      try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
    }
    let archive = temp.appending(path: "test.tar.gz")
    let tar = Process()
    tar.executableURL = URL(filePath: "/usr/bin/tar")
    tar.arguments = ["-czf", archive.path, "-C", temp.path, source.lastPathComponent]
    try tar.run()
    tar.waitUntilExit()
    try #require(tar.terminationStatus == 0)
    let bytes = try Data(contentsOf: archive)
    let checksum = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    try check(
      bytes, checksum, temp.appending(path: "Application Support/Mole", directoryHint: .isDirectory)
    )
  }

  @Test func changedArchiveFailsBeforeCreatingFiles() throws {
    try fixture { bytes, checksum, destination in
      #expect(throws: MoleInstaller.Failure.checksum) {
        try MoleInstaller.install(archive: bytes + Data([1]), checksum: checksum, in: destination)
      }
      #expect(!files.fileExists(atPath: destination.deletingLastPathComponent().path))
    }
  }

  @Test func scriptsInstallWithoutShellSetupAndMissingLauncherCanBeRestored() throws {
    try fixture { bytes, checksum, destination in
      try MoleInstaller.install(archive: bytes, checksum: checksum, in: destination)
      let launcher = destination.appending(path: "mole")
      for name in ["mole", "bin/clean.sh", "bin/history.sh"] {
        #expect(files.isExecutableFile(atPath: destination.appending(path: name).path))
      }
      #expect(!files.fileExists(atPath: destination.appending(path: "install.sh").path))
      let note = destination.appending(path: "note.txt")
      try Data("leave me".utf8).write(to: note)
      try files.removeItem(at: launcher)
      try MoleInstaller.install(archive: bytes, checksum: checksum, in: destination)
      #expect(files.isExecutableFile(atPath: launcher.path))
      #expect(try String(contentsOf: note, encoding: .utf8) == "leave me")
      #expect(
        try files.contentsOfDirectory(atPath: destination.deletingLastPathComponent().path) == [
          "Mole"
        ])
    }
  }

  @Test func symlinkedDestinationCannotRedirectLauncherRepair() throws {
    try fixture { bytes, checksum, destination in
      let original = destination.deletingLastPathComponent().appending(path: "other")
      try MoleInstaller.install(archive: bytes, checksum: checksum, in: original)
      let launcher = original.appending(path: "mole")
      try files.removeItem(at: launcher)
      try files.createSymbolicLink(at: destination, withDestinationURL: original)
      #expect(throws: MoleInstaller.Failure.occupied) {
        try MoleInstaller.install(archive: bytes, checksum: checksum, in: destination)
      }
      #expect(!files.fileExists(atPath: launcher.path))
    }
  }

  @Test func existingLauncherAndChangedScriptsAreNeverReplaced() throws {
    try fixture { bytes, checksum, destination in
      try MoleInstaller.install(archive: bytes, checksum: checksum, in: destination)
      let launcher = destination.appending(path: "mole")
      try Data("existing".utf8).write(to: launcher)
      #expect(throws: MoleInstaller.Failure.occupied) {
        try MoleInstaller.install(archive: bytes, checksum: checksum, in: destination)
      }
      #expect(try String(contentsOf: launcher, encoding: .utf8) == "existing")
      try files.removeItem(at: launcher)
      let script = destination.appending(path: "lib/core/common.sh")
      try Data("modified".utf8).write(to: script)
      #expect(throws: MoleInstaller.Failure.occupied) {
        try MoleInstaller.install(archive: bytes, checksum: checksum, in: destination)
      }
      #expect(!files.fileExists(atPath: launcher.path))
      #expect(try String(contentsOf: script, encoding: .utf8) == "modified")
    }
  }
}
