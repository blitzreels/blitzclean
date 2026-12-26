import AppKit
import Foundation

enum CleanSource: String, CaseIterable, Sendable {
  case trash, downloads, temporary, caches, projects, files

  static let automatic: Set<Self> = [.temporary, .caches, .projects]

  var label: String {
    switch self {
    case .trash: "Trash"
    case .downloads: "Downloads"
    case .temporary: "temporary files"
    case .caches: "caches"
    case .projects: "projects"
    case .files: "large files"
    }
  }
}

struct CleanCacheFolder: Sendable {
  let path: String
  let note: String
  let minimumAge: TimeInterval
  var owner: String?
}

struct CleanProject: Sendable {
  let item: StorageItem
  let content: ContentReading
  let blocker: String?
}

struct CleanScope: Sendable {
  let volume: String
  let trash: [String]
  let downloads: [String]
  let temporary: [String]
  let caches: [CleanCacheFolder]
  let files: [String]
  let projectItems: (@Sendable () -> [CleanProject])?
  let linkRoots: [String]
  let minimumFileBytes: UInt64
  let settledAfter: TimeInterval
  let now: Date
  let openApps: [String: String]
  let eligible: @Sendable (String) -> Bool
  let usedOn: @Sendable (URL) -> [Date]

  var isStartup: Bool { volume == "/" }

  var sources: [CleanSource] {
    CleanSource.allCases.filter { source in
      switch source {
      case .trash: !trash.isEmpty
      case .downloads: !downloads.isEmpty
      case .temporary: !temporary.isEmpty
      case .caches: !caches.isEmpty
      case .projects: projectItems != nil
      case .files: !files.isEmpty
      }
    }
  }

  static func startup(openApps: [String: String]) -> Self {
    let home = FileManager.default.homeDirectoryForCurrentUser.path
    let temporary = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath()
      .standardizedFileURL.path
    let catalog = DriveCatalog(.init(home: home, temporary: temporary, systemRoots: []))
    let caches = catalog.specs.filter {
      $0.removal == .deleteContents && $0.id != "caches.temporary"
    }.flatMap { spec in
      spec.paths.map {
        CleanCacheFolder(path: $0, note: spec.title, minimumAge: max(spec.minimumAge, 3_600))
      }
    }
    let unlisted: Set<String> = [
      "Library", "Applications", "Public", "Downloads", "Desktop",
    ]
    let folders =
      (try? FileManager.default.contentsOfDirectory(atPath: home))?.filter {
        !$0.hasPrefix(".") && !unlisted.contains($0)
      }.map { home + "/" + $0 } ?? []
    return .init(
      volume: "/", trash: [home + "/.Trash"],
      downloads: [home + "/Downloads", home + "/Desktop"] + screenshots(home),
      temporary: ["/private/tmp", temporary],
      caches: caches + [
        .init(path: home + "/.npm/_npx", note: "npx packages", minimumAge: 3_600)
      ] + downloadedCode(home), files: folders.sorted(),
      projectItems: { projects(.init()) },
      linkRoots: DeveloperLocations.projectRoots(home: home),
      minimumFileBytes: 50_000_000, settledAfter: settledAge(), now: .now, openApps: openApps,
      eligible: ReviewFileDeletion.canDeleteWhenChosen, usedOn: FileUsage.dates)
  }

  private static func screenshots(_ home: String) -> [String] {
    guard
      let chosen = UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location")
    else { return [] }
    let path = (chosen as NSString).expandingTildeInPath
    guard path.hasPrefix(home + "/"), RemovalGate.protection(path) == nil,
      !path.hasPrefix(home + "/Downloads/"), !path.hasPrefix(home + "/Desktop/")
    else { return [] }
    return [path]
  }

  static func external(_ path: String) -> Self {
    .init(
      volume: path, trash: [path + "/.Trashes/\(getuid())"], downloads: [],
      temporary: [], caches: [], files: [path],
      projectItems: {
        projects(.init(root: path, limit: .init(seconds: 90, entries: 3_000_000)))
      },
      linkRoots: DeveloperLocations.projectRoots(
        home: FileManager.default.homeDirectoryForCurrentUser.path),
      minimumFileBytes: 50_000_000, settledAfter: 48 * 3_600, now: .now, openApps: [:],
      eligible: ReviewFileDeletion.canDeleteWhenChosen, usedOn: FileUsage.dates)
  }

  static func settledAge() -> TimeInterval {
    let available = CleanupVolume.read(NSHomeDirectory())?.available ?? 0
    return DiskSpacePolicy.risk(available) == .normal ? 48 * 3_600 : 24 * 3_600
  }

  private static func downloadedCode(_ home: String) -> [CleanCacheFolder] {
    let support = home + "/Library/Application Support/"
    let clang = (NSTemporaryDirectory() as NSString).deletingLastPathComponent + "/C/clang"
    return [
      .init(
        path: support + "Google/GoogleUpdater/crx_cache", note: "Chrome update downloads",
        minimumAge: 86_400),
      .init(
        path: support + "Cursor/CachedData", note: "Cursor code cache", minimumAge: 86_400,
        owner: "com.todesktop.230313mzl4w4u92"),
      .init(
        path: support + "Code/CachedData", note: "VS Code code cache", minimumAge: 86_400,
        owner: "com.microsoft.VSCode"),
      .init(
        path: ReviewFile.canonicalPath(clang) ?? clang, note: "Compiler module cache",
        minimumAge: 86_400),
    ]
  }

  struct ProjectSearch {
    var root: String?
    var limit = StorageBreakdownScanner.LocationLimit(seconds: 15, entries: 150_000)
  }

  static func projects(_ search: ProjectSearch) -> [CleanProject] {
    let readings = ProjectReadings()
    var scanner = StorageBreakdownScanner(measure: { path in
      guard
        let content = ContentReading.read(
          .init(path: path, collectFilesFrom: .max, unusedSince: .distantFuture))
      else { return nil }
      readings.record(.init(path: path, content: content))
      return .init(allocated: content.bytes, content: content.bytes)
    })
    scanner.locationLimit = search.limit
    return scanner.scan(.init(projectRoot: search.root, onUpdate: { _ in })).categories
      .flatMap(\.items).compactMap { item in
        guard item.cleanupKind != .simulatorCache, let content = readings[item.path] else {
          return nil
        }
        if case .blocked(let reason) = item.cleanupAvailability {
          return .init(item: item, content: content, blocker: reason)
        }
        return .init(item: item, content: content, blocker: nil)
      }
  }

  @MainActor static func runningApps() -> [String: String] {
    var names: [String: String] = [:]
    for app in NSWorkspace.shared.runningApplications {
      guard let id = app.bundleIdentifier else { continue }
      names[id] = app.localizedName ?? id
    }
    return names
  }
}

private final class ProjectReadings: @unchecked Sendable {
  struct Reading {
    let path: String
    let content: ContentReading
  }

  private let lock = NSLock()
  private var values: [String: ContentReading] = [:]

  subscript(path: String) -> ContentReading? { lock.withLock { values[path] } }

  func record(_ reading: Reading) {
    lock.withLock { values[reading.path] = reading.content }
  }
}
