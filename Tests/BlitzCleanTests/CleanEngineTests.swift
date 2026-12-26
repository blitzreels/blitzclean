import Darwin
import Foundation
import Testing

@testable import BlitzClean

struct CleanFixture {
  let root: String

  init() throws {
    let base = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path
    let physical = try #require(ReviewFile.canonicalPath(base))
    root = physical + "/clean-engine-\(UUID().uuidString)"
    try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
  }

  func remove() { try? FileManager.default.removeItem(atPath: root) }

  struct File {
    let path: String
    let megabytes: Int
    let seed: UInt8
    let daysOld: Double
  }

  @discardableResult func write(_ file: File) throws -> String {
    let path = root + "/" + file.path
    let folder = (path as NSString).deletingLastPathComponent
    try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
    let bytes = (0..<file.megabytes * 1_000_000).map {
      UInt8(truncatingIfNeeded: $0 &* 31 &+ Int(file.seed) &+ $0 >> 8)
    }
    try Data(bytes).write(to: URL(fileURLWithPath: path))
    try age(path, days: file.daysOld)
    return path
  }

  func age(_ path: String, days: Double) throws {
    try FileManager.default.setAttributes(
      [.modificationDate: Date.now.addingTimeInterval(-days * 86_400)], ofItemAtPath: path)
  }

  func path(_ name: String) -> String { root + "/" + name }

  func scope(_ sources: Set<CleanSource>) -> CleanScope {
    let root = path("projects")
    let search: @Sendable () -> [CleanProject] = { CleanScope.projects(.init(root: root)) }
    return CleanScope(
      volume: "/", trash: sources.contains(.trash) ? [path("Trash")] : [],
      downloads: sources.contains(.downloads) ? [path("Downloads")] : [],
      temporary: sources.contains(.temporary) ? [path("tmp")] : [],
      caches: sources.contains(.caches)
        ? [.init(path: path("Caches"), note: "App caches", minimumAge: 3_600)] : [],
      files: sources.contains(.files) ? [path("Movies")] : [],
      projectItems: sources.contains(.projects) ? search : nil, linkRoots: [root],
      minimumFileBytes: 2_000_000, settledAfter: 48 * 3_600, now: .now,
      openApps: ["com.example.open": "Example"],
      eligible: { _ in true }, usedOn: { _ in [] })
  }

  struct Scan {
    let source: CleanSource
    var open = OpenPaths.none
    var images = MountedImages(volumes: [:])
    var checks = CleanContentChecks()
  }

  func scan(_ request: Scan) -> [CleanItem] {
    let scanner = CleanScanner(
      scope: scope([request.source]), open: request.open, images: request.images,
      checks: request.checks)
    let found = FoundItems()
    scanner.scan(request.source) { if $0.finished { found.set($0.items) } }
    return found.items
  }
}

final class FoundItems: @unchecked Sendable {
  private let lock = NSLock()
  private var value: [CleanItem] = []
  var items: [CleanItem] { lock.withLock { value } }
  func set(_ items: [CleanItem]) { lock.withLock { value = items } }
}

struct CleanEngineTests {
  private static let remover = CleanRemover(
    openPaths: { .success(.none) }, projectReady: { _ in .ready })

  private func delete(_ items: [CleanItem]) -> CleanOutcome {
    Self.remover.run(.init(items: items, method: .permanent, progress: { _ in }))
  }

  private func zip(_ input: (fixture: CleanFixture, name: String, contents: String)) throws {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
    process.arguments = ["-q0r", input.name, input.contents]
    process.currentDirectoryURL = URL(fileURLWithPath: input.fixture.path("Downloads"))
    try process.run()
    process.waitUntilExit()
    #expect(process.terminationStatus == 0)
    try input.fixture.age(input.fixture.path("Downloads/" + input.name), days: 3)
  }

  @Test func zipIsOfferedOnlyWhenEveryUnpackedFileMatches() throws {
    let fixture = try CleanFixture()
    defer { fixture.remove() }
    try fixture.write(.init(path: "Downloads/talks/a.bin", megabytes: 2, seed: 1, daysOld: 3))
    try fixture.write(.init(path: "Downloads/talks/b.bin", megabytes: 1, seed: 2, daysOld: 3))
    try zip((fixture, "talks.zip", "talks"))
    let zipped = try #require(
      fixture.scan(.init(source: .downloads)).first { $0.name == "talks.zip" })
    #expect(zipped.category == .unpacked)
    #expect(zipped.preselected)
    #expect(
      Set(zipped.backing.files.map(\.path)) == [
        fixture.path("Downloads/talks/a.bin"), fixture.path("Downloads/talks/b.bin"),
      ])

    try fixture.write(.init(path: "Downloads/talks/b.bin", megabytes: 1, seed: 9, daysOld: 3))
    let changed = try #require(
      fixture.scan(.init(source: .downloads)).first { $0.name == "talks.zip" })
    #expect(changed.category == .archives)
    #expect(!changed.preselected)
  }

  @Test func zipStaysWhenItsUnpackedFileIsDeletedWithIt() throws {
    let fixture = try CleanFixture()
    defer { fixture.remove() }
    let photo = try fixture.write(
      .init(path: "Downloads/photo.mov", megabytes: 2, seed: 1, daysOld: 9))
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/bsdtar")
    process.arguments = [
      "--format", "zip", "--options", "zip:compression=store", "-cf", "photo.zip", "./photo.mov",
    ]
    process.currentDirectoryURL = URL(fileURLWithPath: fixture.path("Downloads"))
    try process.run()
    process.waitUntilExit()
    let archive = fixture.path("Downloads/photo.zip")
    try fixture.age(archive, days: 3)
    #expect(ZipDirectory.entries(archive)?.map(\.name) == ["./photo.mov"])

    let items = fixture.scan(.init(source: .downloads))
    #expect(items.first { $0.path == archive }?.category == .unpacked)
    let outcome = delete(items)
    #expect(outcome.removed.map(\.path) == [photo])
    #expect(outcome.kept.map(\.item.path) == [archive])
    #expect(FileManager.default.fileExists(atPath: archive))
  }

  @Test func zipStaysWhenItsUnpackedFolderWasEmptied() throws {
    let fixture = try CleanFixture()
    defer { fixture.remove() }
    try fixture.write(.init(path: "Downloads/talks/a.bin", megabytes: 2, seed: 1, daysOld: 3))
    let second = try fixture.write(
      .init(path: "Downloads/talks/b.bin", megabytes: 1, seed: 2, daysOld: 3))
    try zip((fixture, "talks.zip", "talks"))
    let checks = CleanContentChecks()
    let zipped = try #require(
      fixture.scan(.init(source: .downloads, checks: checks)).first { $0.name == "talks.zip" })
    #expect(zipped.category == .unpacked)

    try FileManager.default.removeItem(atPath: second)
    #expect(delete([zipped]).removed.isEmpty)
    #expect(FileManager.default.fileExists(atPath: zipped.path))
    let rescanned = try #require(
      fixture.scan(.init(source: .downloads, checks: checks)).first { $0.name == "talks.zip" })
    #expect(rescanned.category == .archives)
    #expect(!rescanned.preselected)
  }

  @Test func zipStaysWhenItsUnpackedCopyWasEdited() throws {
    let fixture = try CleanFixture()
    defer { fixture.remove() }
    try fixture.write(.init(path: "Downloads/talks/a.bin", megabytes: 2, seed: 1, daysOld: 3))
    try zip((fixture, "talks.zip", "talks"))
    let checks = CleanContentChecks()
    let zipped = try #require(
      fixture.scan(.init(source: .downloads, checks: checks)).first { $0.name == "talks.zip" })
    try fixture.write(.init(path: "Downloads/talks/a.bin", megabytes: 2, seed: 5, daysOld: 1))
    #expect(delete([zipped]).removed.isEmpty)
    let rescanned = try #require(
      fixture.scan(.init(source: .downloads, checks: checks)).first { $0.name == "talks.zip" })
    #expect(rescanned.category == .archives)
  }

  @Test func zipIsNotSafeWhenTheUnpackedNameDiffersOnlyByCase() throws {
    let fixture = try CleanFixture()
    defer { fixture.remove() }
    let photo = try fixture.write(
      .init(path: "Downloads/Photo.MOV", megabytes: 2, seed: 1, daysOld: 9))
    try zip((fixture, "photo.zip", "Photo.MOV"))
    try FileManager.default.moveItem(atPath: photo, toPath: fixture.path("Downloads/photo.mov"))
    let archive = fixture.path("Downloads/photo.zip")
    let outcome = delete(
      fixture.scan(.init(source: .downloads)).filter { $0.path != archive || $0.preselected })
    #expect(!outcome.removed.map(\.path).contains(archive))
    #expect(FileManager.default.fileExists(atPath: archive))
  }

  @Test func nodeModulesAreDeletedOnlyWhenTheyCanBeReinstalled() throws {
    let fixture = try CleanFixture()
    defer { fixture.remove() }
    for name in ["old", "recent", "unlocked", "shared"] {
      let days: Double = name == "recent" ? 2 : 60
      for file in ["package.json", "package-lock.json"]
      where !(name == "unlocked" && file == "package-lock.json") {
        try fixture.write(
          .init(path: "projects/\(name)/\(file)", megabytes: 0, seed: 0, daysOld: days))
      }
      try fixture.write(
        .init(
          path: "projects/\(name)/node_modules/pkg/index.js", megabytes: 11, seed: 3,
          daysOld: days))
    }
    try FileManager.default.createDirectory(
      atPath: fixture.path("projects/branch"), withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(
      atPath: fixture.path("projects/branch/node_modules"),
      withDestinationPath: fixture.path("projects/shared/node_modules"))

    let items = fixture.scan(.init(source: .projects))
    let byName = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0) })
    #expect(Set(byName.keys) == ["old", "recent", "unlocked", "shared"])
    #expect(items.allSatisfy { $0.category == .dependencies })
    #expect(items.filter(\.preselected).map(\.name) == ["old"])
    #expect(byName["unlocked"]?.held == "No exact reinstall lock")
    #expect(byName["shared"]?.held?.contains("Also used by") == true)
    #expect(byName["recent"]?.held == nil)

    let outcome = CleanRemover.system.run(
      .init(
        items: try ["old", "recent"].map { try #require(byName[$0]) }, method: .permanent,
        progress: { _ in }))
    #expect(outcome.removed.count == 2)
    #expect(!FileManager.default.fileExists(atPath: fixture.path("projects/old/node_modules")))
    #expect(FileManager.default.fileExists(atPath: fixture.path("projects/old/package.json")))
    #expect(
      FileManager.default.fileExists(atPath: fixture.path("projects/shared/node_modules/pkg")))
  }

  @Test func duplicateDownloadsKeepOneCopy() throws {
    let fixture = try CleanFixture()
    defer { fixture.remove() }
    let original = try fixture.write(
      .init(path: "Downloads/clip.mp4", megabytes: 3, seed: 1, daysOld: 9))
    let copy = try fixture.write(
      .init(path: "Downloads/clip (1).mp4", megabytes: 3, seed: 1, daysOld: 2))
    try fixture.write(.init(path: "Downloads/other.mp4", megabytes: 3, seed: 7, daysOld: 2))
    let items = fixture.scan(.init(source: .downloads))
    let duplicates = items.filter { $0.category == .duplicates }
    #expect(duplicates.map(\.path) == [copy])
    #expect(items.first { $0.path == original }?.category == .videos)
    #expect(items.filter(\.preselected).map(\.path) == [copy])

    let outcome = delete(items.filter { $0.path == copy || $0.path == original })
    #expect(outcome.removed.map(\.path) == [original])
    #expect(outcome.kept.map(\.item.path) == [copy])
    #expect(FileManager.default.fileExists(atPath: copy))
  }

  @Test func personalFilesAreListedButNeverPreselected() throws {
    let fixture = try CleanFixture()
    defer { fixture.remove() }
    try fixture.write(.init(path: "Movies/wedding.mov", megabytes: 4, seed: 1, daysOld: 400))
    try fixture.write(
      .init(path: "Movies/deep/a/b/backup.zip", megabytes: 3, seed: 2, daysOld: 400))
    try fixture.write(.init(path: "Movies/deep/scan.raw", megabytes: 3, seed: 3, daysOld: 400))
    try fixture.write(.init(path: "Movies/small.mov", megabytes: 1, seed: 4, daysOld: 400))
    try fixture.write(.init(path: "Movies/node_modules/x.bin", megabytes: 3, seed: 5, daysOld: 400))
    try fixture.write(
      .init(path: "Movies/Library.photoslibrary/p.mov", megabytes: 3, seed: 6, daysOld: 400))
    try fixture.write(
      .init(path: "Movies/disk.sparsebundle/bands/0", megabytes: 3, seed: 7, daysOld: 400))
    let items = fixture.scan(.init(source: .files))
    let found = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.category) })
    #expect(found == ["wedding.mov": .videos, "backup.zip": .archives, "scan.raw": .largeFiles])
    #expect(items.filter(\.preselected).isEmpty)
    #expect(items.allSatisfy { CleanAge.halfYear.covers(.init(item: $0, now: .now)) })
  }

  @Test func scratchFoldersWaitUntilNothingInsideIsRecent() throws {
    let fixture = try CleanFixture()
    defer { fixture.remove() }
    func session(_ input: (name: String, days: Double)) throws {
      let folder = "tmp/claude-501/-Users-me-dev-app/\(input.name)"
      try fixture.write(
        .init(path: folder + "/out.bin", megabytes: 2, seed: 1, daysOld: input.days))
      try fixture.age(fixture.path(folder), days: input.days)
    }
    try session(("old", 3))
    try session(("yesterday", 1))
    try session(("running", 0.01))
    let items = fixture.scan(.init(source: .temporary))
    let chosen = Dictionary(
      uniqueKeysWithValues: items.map { (PathName.last($0.path), $0.preselected) })
    #expect(chosen == ["old": true, "yesterday": false])
  }

  @Test func itemsInUseAreHeldWithTheReason() throws {
    let fixture = try CleanFixture()
    defer { fixture.remove() }
    let open = try fixture.write(
      .init(path: "Caches/tool/a.bin", megabytes: 2, seed: 1, daysOld: 5))
    let app = try fixture.write(
      .init(path: "Caches/com.example.open/a.bin", megabytes: 2, seed: 2, daysOld: 5))
    let idle = try fixture.write(
      .init(path: "Caches/idle/a.bin", megabytes: 2, seed: 3, daysOld: 5))
    for path in [open, app, idle] {
      try fixture.age((path as NSString).deletingLastPathComponent, days: 5)
    }
    let items = fixture.scan(
      .init(
        source: .caches,
        open: .init(.init(files: "p42\nn\(open)\n", commands: "", ownProcess: 1))))
    let held = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.held) })
    #expect(held["tool"] == "In use right now")
    #expect(held["com.example.open"] == "Example is open · quit it first")
    #expect(held["idle"] == .some(nil))
    #expect(items.filter(\.preselected).map(\.name) == ["idle"])
  }

  @Test func mountedInstallerIsHeldUntilEjected() throws {
    let fixture = try CleanFixture()
    defer { fixture.remove() }
    let path = try fixture.write(
      .init(path: "Downloads/App.dmg", megabytes: 2, seed: 1, daysOld: 5))
    let mark = "0081;00000000;Safari;"
    #expect(setxattr(path, "com.apple.quarantine", mark, mark.utf8.count, 0, 0) == 0)
    let mounted = try #require(
      fixture.scan(.init(source: .downloads, images: .init(volumes: [path: "App"]))).first)
    #expect(mounted.category == .installers)
    #expect(mounted.held == "Open as “App” · eject it first")
    #expect(!mounted.preselected)
    #expect(try #require(fixture.scan(.init(source: .downloads)).first).preselected)
  }

  @Test func deletingFreesTheFileAndReportsWhatStayed() throws {
    let fixture = try CleanFixture()
    defer { fixture.remove() }
    let gone = try fixture.write(.init(path: "Movies/old.mov", megabytes: 3, seed: 1, daysOld: 90))
    let edited = try fixture.write(
      .init(path: "Movies/new.mov", megabytes: 3, seed: 2, daysOld: 90))
    let items = fixture.scan(.init(source: .files))
    #expect(items.count == 2)
    try fixture.write(.init(path: "Movies/new.mov", megabytes: 3, seed: 3, daysOld: 0))
    let outcome = delete(items)
    #expect(outcome.removed.map(\.path) == [gone])
    #expect(outcome.removedBytes >= 3_000_000)
    #expect(outcome.kept.map(\.item.path) == [edited])
    #expect(!FileManager.default.fileExists(atPath: gone))
    #expect(FileManager.default.fileExists(atPath: edited))
  }

  @Test func readOnlyFoldersInsideACacheAreStillDeleted() throws {
    let fixture = try CleanFixture()
    defer { fixture.remove() }
    try fixture.write(.init(path: "Caches/go/pkg/a.bin", megabytes: 2, seed: 1, daysOld: 5))
    let locked = fixture.path("Caches/go/pkg")
    chmod(locked, 0o555)
    try fixture.age(fixture.path("Caches/go"), days: 5)
    try fixture.age(locked, days: 5)
    let outcome = delete(fixture.scan(.init(source: .caches)))
    #expect(outcome.kept.isEmpty)
    #expect(!FileManager.default.fileExists(atPath: fixture.path("Caches/go")))
  }

  @Test func nothingIsDeletedWhenOpenFilesCannotBeRead() throws {
    let fixture = try CleanFixture()
    defer { fixture.remove() }
    let path = try fixture.write(.init(path: "Movies/old.mov", megabytes: 3, seed: 1, daysOld: 90))
    let remover = CleanRemover(
      openPaths: { .failure(.init(reason: "lsof timed out")) },
      projectReady: { _ in .ready })
    let outcome = remover.run(
      .init(items: fixture.scan(.init(source: .files)), method: .permanent, progress: { _ in }))
    #expect(outcome.removed.isEmpty)
    #expect(FileManager.default.fileExists(atPath: path))
  }

  @Test func clonesCountOnlyTheSpaceDeletingThemFrees() throws {
    let fixture = try CleanFixture()
    defer { fixture.remove() }
    let original = try fixture.write(
      .init(path: "Movies/a.mov", megabytes: 4, seed: 1, daysOld: 90))
    let written = open(original, O_RDONLY)
    #expect(fcntl(written, F_FULLFSYNC) == 0)
    close(written)
    #expect(clonefile(original, fixture.path("Movies/b.mov"), 0) == 0)
    #expect(fixture.scan(.init(source: .files)).isEmpty)
  }

  @Test func openPathsMatchWholeNamesOnly() {
    let open = OpenPaths(
      .init(
        files: "p7\ncBlitzClean\nn/a/own\np8\ncffmpeg\nn/a/cache/file\nn/b/movie.mov\n",
        commands: "/usr/bin/top\n/opt/bin/node /c/tool/run.js --out=/d/clips2 '/e/a.zip'\n",
        ownProcess: 7))
    #expect(open.use("/a/cache") == "In use by ffmpeg")
    #expect(open.use("/b/movie.mov") == "In use by ffmpeg")
    #expect(open.use("/c/tool") == "In use by node")
    #expect(open.use("/d/clips2") == "In use by node")
    #expect(open.use("/e/a.zip") == "In use by node")
    #expect(open.use("/d/clips") == nil)
    #expect(open.use("/a/cach") == nil)
    #expect(open.use("/a/own") == nil)
    #expect(open.use("/b/movie") == nil)
    #expect(OpenPaths.none.use("/a") == nil)
  }

  @Test func scansThisMacWhenRequested() async throws {
    guard let volume = ProcessInfo.processInfo.environment["BLITZCLEAN_LIVE_SCAN"] else { return }
    let scope: CleanScope
    if volume == "/" {
      scope = .startup(openApps: await CleanScope.runningApps())
    } else {
      scope = .external(volume)
    }
    let scanner = CleanScanner(
      scope: scope, open: try OpenPaths.read().get(), images: .read(), checks: .init())
    await withTaskGroup(of: String.self) { group in
      for source in scope.sources {
        group.addTask {
          let start = Date.now
          let found = FoundItems()
          scanner.scan(source) { if $0.finished { found.set($0.items) } }
          var lines = [
            "== \(source.rawValue) \(String(format: "%.1f", Date.now.timeIntervalSince(start))) s"
          ]
          for (category, items) in Dictionary(grouping: found.items, by: \.category) {
            let chosen = items.filter(\.preselected)
            lines.append(
              "\(category.rawValue): \(items.count) items \(ByteText.full(items.reduce(0) { $0 + $1.bytes })) · preselected \(chosen.count) \(ByteText.full(chosen.reduce(0) { $0 + $1.bytes })) · held \(items.filter { $0.held != nil }.count)"
            )
            for item in items.sorted(by: { $0.bytes > $1.bytes }).prefix(9) {
              lines.append(
                "   \(item.preselected ? "x" : " ") \(ByteText.full(item.bytes)) \(item.name) | \(item.note) | \(item.held ?? "") | \(Int(scope.now.timeIntervalSince(item.lastUsed) / 86_400))d"
              )
            }
          }
          return lines.joined(separator: "\n")
        }
      }
      for await text in group { print(text) }
    }
  }
}
