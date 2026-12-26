import CryptoKit
import Darwin
import Foundation

enum CleanupDataKind: Sendable {
  case cache
  case diagnosticReport

  var minimumAgeDays: Int { self == .cache ? 7 : 30 }
}

struct CacheRule: Sendable {
  let title: String
  let path: String
  let recipe: String
  let owners: Set<String>
  let kind: CleanupDataKind

  static var standard: [Self] {
    let home = FileManager.default.homeDirectoryForCurrentUser.path
    return [
      .init(
        title: "npm downloads", path: home + "/.npm/_cacache",
        recipe: "npm downloads packages again when needed.", owners: ["npm", "pnpm"],
        kind: .cache),
      .init(
        title: "pnpm cache", path: home + "/Library/Caches/pnpm",
        recipe: "pnpm downloads package metadata and archives again when needed.",
        owners: ["pnpm"], kind: .cache),
      .init(
        title: "uv cache", path: home + "/.cache/uv",
        recipe: "uv downloads Python wheels and packages again when needed.", owners: ["uv"],
        kind: .cache),
      .init(
        title: "SwiftPM cache", path: home + "/Library/Caches/org.swift.swiftpm",
        recipe: "Swift Package Manager downloads package repositories again when needed.",
        owners: ["swift-package"], kind: .cache),
      .init(
        title: "Playwright browsers", path: home + "/Library/Caches/ms-playwright",
        recipe: "Playwright downloads browser binaries again when tests run.",
        owners: ["playwright"], kind: .cache),
      .init(
        title: "Device debug symbols", path: home + "/Library/Developer/Xcode/iOS DeviceSupport",
        recipe: "Xcode extracts symbols again when that iPhone connects.", owners: ["Xcode"],
        kind: .cache),
      .init(
        title: "watchOS debug symbols",
        path: home + "/Library/Developer/Xcode/watchOS DeviceSupport",
        recipe: "Xcode extracts symbols again when that Apple Watch connects.", owners: ["Xcode"],
        kind: .cache),
      .init(
        title: "Homebrew downloads", path: home + "/Library/Caches/Homebrew/downloads",
        recipe: "Homebrew downloads installers again when needed.", owners: ["brew"],
        kind: .cache),
      .init(
        title: "pip cache", path: home + "/Library/Caches/pip",
        recipe: "pip downloads and builds packages again.", owners: ["pip", "pip3"], kind: .cache),
      .init(
        title: "pip downloads", path: home + "/.cache/pip",
        recipe: "pip downloads and builds packages again.", owners: ["pip", "pip3"], kind: .cache),
      .init(
        title: "Yarn cache", path: home + "/Library/Caches/Yarn",
        recipe: "Yarn downloads packages again.", owners: ["yarn"], kind: .cache),
      .init(
        title: "Bun cache", path: home + "/.bun/install/cache",
        recipe: "Bun downloads packages again when needed.", owners: ["bun"], kind: .cache),
      .init(
        title: "Gradle caches", path: home + "/.gradle/caches",
        recipe: "Gradle downloads dependencies again on the next build.", owners: ["gradle"],
        kind: .cache),
      .init(
        title: "Cargo cache", path: home + "/.cargo/registry/cache",
        recipe: "Cargo downloads crates again on the next build.", owners: ["cargo"], kind: .cache),
      .init(
        title: "Node native build cache", path: home + "/Library/Caches/node-gyp",
        recipe: "node-gyp downloads Node headers again when building native addons.",
        owners: ["node-gyp"], kind: .cache),
      .init(
        title: "Electron downloads", path: home + "/Library/Caches/electron",
        recipe: "Electron downloads binaries again when needed.", owners: ["electron-builder"],
        kind: .cache),
      .init(
        title: "Codex cache", path: home + "/.codex/cache",
        recipe: "Codex rebuilds its cache automatically.", owners: [], kind: .cache),
      .init(
        title: "Xcode build data", path: home + "/Library/Developer/Xcode/DerivedData",
        recipe: "Xcode rebuilds indexes and intermediates. The next build takes longer.",
        owners: ["Xcode"], kind: .cache),
    ] + SystemDataCatalog.rules(home: home)
  }

  func accepts(_ path: String) -> Bool {
    guard kind == .diagnosticReport else { return true }
    var info = stat()
    return lstat(path, &info) == 0 && info.st_mode & S_IFMT == S_IFREG
      && ["ips", "crash", "diag", "hang", "spin"].contains(
        URL(fileURLWithPath: path).pathExtension.lowercased())
  }
}

struct CacheTree: Equatable, Sendable {
  let fingerprint: String
  let bytes: UInt64
  let newest: Date
}

struct CacheCandidate: Identifiable, Sendable {
  let path: String
  let rule: CacheRule
  let tree: CacheTree
  let minimumAgeDays: Int
  var id: String { path }
  var name: String { PathName.last(path) }

  init(path: String, rule: CacheRule, tree: CacheTree, minimumAgeDays: Int? = nil) {
    self.path = path
    self.rule = rule
    self.tree = tree
    self.minimumAgeDays = minimumAgeDays ?? rule.kind.minimumAgeDays
  }

  var displayName: String {
    let parts = name.split(separator: "--", maxSplits: 1)
    if parts.count == 2, parts[0].count == 64, parts[0].allSatisfy(\.isHexDigit) {
      return String(parts[1])
    }
    return name
  }
}

struct CacheScanRequest: Sendable {
  let rules: [CacheRule]
  let date: Date
  /// Optional override for `.cache` minimum age (e.g. 1 day when disk space is below reserve).
  let cacheMinimumAgeDays: Int?

  init(rules: [CacheRule], date: Date, cacheMinimumAgeDays: Int? = nil) {
    self.rules = rules
    self.date = date
    self.cacheMinimumAgeDays = cacheMinimumAgeDays
  }

  func minimumAgeDays(for kind: CleanupDataKind) -> Int {
    kind == .cache ? (cacheMinimumAgeDays ?? kind.minimumAgeDays) : kind.minimumAgeDays
  }
}

struct CacheScanResult: Sendable {
  let candidates: [CacheCandidate]
  let notes: [String]
  let cacheMinimumAgeDays: Int

  init(
    candidates: [CacheCandidate], notes: [String],
    cacheMinimumAgeDays: Int = CleanupDataKind.cache.minimumAgeDays
  ) {
    self.candidates = candidates
    self.notes = notes
    self.cacheMinimumAgeDays = cacheMinimumAgeDays
  }
}

enum CacheCleanError: LocalizedError {
  case outsideRoot, changed, recent, busy, unverified, limit
  var errorDescription: String? {
    switch self {
    case .outsideRoot: "This item is outside the supported caches or is a symbolic link."
    case .changed: "This cache changed after the scan. Scan again to review it."
    case .recent: "This item is too recent for this cleanup rule. It stays on your Mac."
    case .busy: "A process is using this cache or its package manager. Close it and scan again."
    case .unverified: "Activity or disk checks could not be completed. This cache was kept."
    case .limit: "This cache exceeds the scan limit. Review it in Finder."
    }
  }
}

enum CacheCleaner {
  struct TreeRequest {
    let path: String
    let deadline: Date
    var olderThan: Date? = nil
  }

  static func tree(_ request: TreeRequest) throws -> CacheTree {
    var queue = [request.path]
    var cursor = 0
    var bytes: UInt64 = 0
    var newest = Date.distantPast
    var hasher = SHA256()
    while cursor < queue.count {
      guard cursor < 250_000, Date.now < request.deadline else { throw CacheCleanError.limit }
      let path = queue[cursor]
      cursor += 1
      var info = stat()
      guard lstat(path, &info) == 0 else { throw CacheCleanError.unverified }
      guard info.st_uid == getuid() else { throw CacheCleanError.unverified }
      let type = info.st_mode & S_IFMT
      guard type == S_IFREG || type == S_IFDIR else { throw CacheCleanError.outsideRoot }
      bytes += AllocatedSize.of(info)
      newest = max(newest, Date(timeIntervalSince1970: Double(info.st_mtimespec.tv_sec)))
      if let cutoff = request.olderThan, newest >= cutoff { throw CacheCleanError.recent }
      let identity =
        "\(path)|\(info.st_dev)|\(info.st_ino)|\(info.st_size)|\(info.st_mtimespec.tv_sec)|\(info.st_mtimespec.tv_nsec)|\(info.st_mode)\n"
      hasher.update(data: Data(identity.utf8))
      if type == S_IFDIR {
        let children = try FileManager.default.contentsOfDirectory(atPath: path).sorted()
        guard queue.count + children.count <= 250_000 else { throw CacheCleanError.limit }
        queue.append(contentsOf: children.map { path + "/" + $0 })
      }
    }
    return CacheTree(
      fingerprint: hasher.finalize().map { String(format: "%02x", $0) }.joined(), bytes: bytes,
      newest: newest)
  }

  static func validateLocation(_ candidate: CacheCandidate) throws {
    let root = candidate.rule.path
    guard ReviewFile.canonicalPath(root) == root,
      ReviewFile.canonicalPath(candidate.path) == candidate.path,
      URL(fileURLWithPath: candidate.path).deletingLastPathComponent().path == root,
      candidate.rule.accepts(candidate.path),
      CleanupVolume.read(candidate.path)?.isInternal == true
    else { throw CacheCleanError.outsideRoot }
  }

  static func processes() throws -> Set<String> {
    let result = CleanupActivity.runCommand(
      .init(executable: "/bin/ps", arguments: ["-axo", "pid=,comm="], timeout: 5))
    guard case .success(let names) = result.read(processNames) else {
      throw CacheCleanError.unverified
    }
    return names
  }

  /// Executable names from `ps -o pid=,comm=`; nil when any row is not a process ID and its command.
  static func processNames(_ output: String) -> Set<String>? {
    guard let rows = ProcessTable.rows(.init(output: output, columns: 2)),
      rows.allSatisfy({ Int32($0[0]) != nil })
    else { return nil }
    return Set(rows.map { URL(fileURLWithPath: String($0[1])).lastPathComponent })
  }

  static func scan(_ request: CacheScanRequest) -> CacheScanResult {
    var candidates: [CacheCandidate] = []
    var notes: [String] = []
    let deadline = Date.now.addingTimeInterval(60)
    guard let owners = try? processes() else {
      return .init(candidates: [], notes: [CacheCleanError.unverified.localizedDescription])
    }
    rules: for rule in request.rules {
      guard FileManager.default.fileExists(atPath: rule.path) else { continue }
      guard Date.now < deadline else {
        notes.append("Scan time limit reached. Some caches were not measured.")
        break
      }
      guard owners.isDisjoint(with: rule.owners) else {
        notes.append("\(rule.title): its tools are running; kept.")
        continue
      }
      guard ReviewFile.canonicalPath(rule.path) == rule.path,
        let children = try? FileManager.default.contentsOfDirectory(atPath: rule.path)
      else {
        notes.append("\(rule.title): folder could not be read or is a link.")
        continue
      }
      let ageDays = request.minimumAgeDays(for: rule.kind)
      let cutoff = request.date.addingTimeInterval(-Double(ageDays) * 86_400)
      for child in children.sorted() {
        if Date.now >= deadline {
          notes.append("Scan time limit reached. Some caches were not measured.")
          break rules
        }
        let path = rule.path + "/" + child
        guard rule.accepts(path) else { continue }
        do {
          let contents = try tree(
            .init(
              path: path, deadline: min(deadline, .now.addingTimeInterval(15)), olderThan: cutoff))
          let candidate = CacheCandidate(
            path: path, rule: rule, tree: contents, minimumAgeDays: ageDays)
          try validateLocation(candidate)
          if contents.bytes > 0 { candidates.append(candidate) }
        } catch CacheCleanError.recent {
          continue
        } catch {
          notes.append("\(rule.title) / \(child): \(error.localizedDescription)")
        }
      }
    }
    return .init(
      candidates: candidates.sorted { $0.tree.bytes > $1.tree.bytes }, notes: notes,
      cacheMinimumAgeDays: request.minimumAgeDays(for: .cache))
  }

  static func delete(_ candidate: CacheCandidate) throws -> CleanupWin {
    try validateLocation(candidate)
    let owners = try processes()
    guard owners.isDisjoint(with: candidate.rule.owners) else { throw CacheCleanError.busy }
    var isDirectory: ObjCBool = false
    _ = FileManager.default.fileExists(atPath: candidate.path, isDirectory: &isDirectory)
    let activity = CleanupActivity.command(
      isDirectory.boolValue ? ["-nP", "+D", candidate.path] : ["-nP", "--", candidate.path])
    if activity.status == 0 { throw CacheCleanError.busy }
    guard activity.status == 1, activity.output.isEmpty else { throw CacheCleanError.unverified }
    let current = try tree(.init(path: candidate.path, deadline: .now.addingTimeInterval(15)))
    guard current == candidate.tree else { throw CacheCleanError.changed }
    guard
      current.newest
        < Date.now.addingTimeInterval(-Double(candidate.minimumAgeDays) * 86_400)
    else {
      throw CacheCleanError.recent
    }
    try validateLocation(candidate)
    let before = CleanupVolume.read(candidate.path)
    try RemovalGate.remove(.init(path: candidate.path, expected: nil, method: .permanent))
    return .init(
      id: UUID().uuidString, date: .now, title: "Cleaned \(candidate.rule.title)",
      paths: [candidate.path],
      before: before, after: before.flatMap { CleanupVolume.read($0.path) }, bytes: current.bytes)
  }
}

protocol QuickCleanDriver: Sendable {
  func scan() async -> CacheScanResult
  func delete(_ candidate: CacheCandidate) async throws -> CleanupWin
}

struct NativeQuickCleanDriver: QuickCleanDriver {
  static func adaptiveCacheAgeDays(availableBytes: UInt64?) -> Int {
    guard let available = availableBytes else { return CleanupDataKind.cache.minimumAgeDays }
    return DiskSpacePolicy.risk(available) > .normal ? 1 : CleanupDataKind.cache.minimumAgeDays
  }

  func scan() async -> CacheScanResult {
    await Task.detached(priority: .utility) {
      let available = CleanupVolume.read(FileManager.default.homeDirectoryForCurrentUser.path)?
        .available
      let ageDays = Self.adaptiveCacheAgeDays(availableBytes: available)
      return CacheCleaner.scan(
        .init(rules: CacheRule.standard, date: .now, cacheMinimumAgeDays: ageDays))
    }.value
  }

  func delete(_ candidate: CacheCandidate) async throws -> CleanupWin {
    try await Task.detached(priority: .utility) { try CacheCleaner.delete(candidate) }.value
  }
}

struct QuickCleanResult: Equatable {
  let removedCount: Int
  let skippedCount: Int
  let removedBytes: UInt64
  let availableGain: UInt64?
}

@MainActor
final class QuickCleanModel: ObservableObject {
  private let driver: any QuickCleanDriver
  private var scanNotes: [String] = []
  @Published private(set) var candidates: [CacheCandidate] = []
  @Published private(set) var notes: [String] = []
  @Published private(set) var cacheAgeDays = CleanupDataKind.cache.minimumAgeDays
  @Published private(set) var isScanning = false
  @Published private(set) var isCleaning = false
  @Published private(set) var scannedAt: Date?
  @Published private(set) var status: String?
  @Published private(set) var completed = 0
  @Published private(set) var total = 0
  @Published private(set) var activeTitle: String?
  @Published private(set) var result: QuickCleanResult?
  @Published var selected: Set<String> = []

  init(driver: any QuickCleanDriver = NativeQuickCleanDriver()) {
    self.driver = driver
  }

  var isBusy: Bool { isScanning || isCleaning }
  var quickCandidates: [CacheCandidate] { candidates.filter { $0.rule.kind == .cache } }
  var quickBytes: UInt64 { quickCandidates.reduce(0) { $0 + $1.tree.bytes } }
  var canClean: Bool { !isBusy && scannedAt != nil && result == nil && !quickCandidates.isEmpty }

  var selectedItems: [CacheCandidate] {
    selected.isEmpty ? [] : candidates.filter { selected.contains($0.path) }
  }
  var selectedBytes: UInt64 {
    candidates.reduce(0) { selected.contains($1.path) ? $0 + $1.tree.bytes : $0 }
  }
  var totalBytes: UInt64 { candidates.reduce(0) { $0 + $1.tree.bytes } }

  func scan() {
    guard !isScanning, !isCleaning else { return }
    isScanning = true
    result = nil
    status = nil
    Task {
      let result = await driver.scan()
      candidates = result.candidates
      cacheAgeDays = result.cacheMinimumAgeDays
      scanNotes = result.notes
      notes = result.notes
      selected.formIntersection(candidates.map(\.path))
      scannedAt = .now
      isScanning = false
    }
  }

  func cleanAll(history: CleanupOverviewModel) {
    guard canClean else { return }
    selected = Set(quickCandidates.map(\.path))
    clean(history: history)
  }

  func clean(history: CleanupOverviewModel) {
    cleanReviewed(.init(items: selectedItems, history: history))
  }

  struct Review {
    let items: [CacheCandidate]
    let history: CleanupOverviewModel
  }

  func cleanReviewed(_ review: Review) {
    guard !isBusy, !review.items.isEmpty else { return }
    let items = review.items
    let history = review.history
    isCleaning = true
    completed = 0
    total = items.count
    result = nil
    activeTitle = nil
    status = "Checking activity before cleanup…"
    Task {
      var failures: [String] = []
      var removed: Set<String> = []
      var removedBytes: UInt64 = 0
      let preservedScanNotes = scanNotes
      let before = CleanupVolume.read(FileManager.default.homeDirectoryForCurrentUser.path)
      for item in items {
        activeTitle = item.rule.title
        do {
          let win = try await driver.delete(item)
          history.record(win)
          removed.insert(item.path)
          removedBytes += item.tree.bytes
        } catch {
          failures.append("\(item.rule.title) / \(item.name): \(error.localizedDescription)")
        }
        completed += 1
        status = "Reviewed \(completed) of \(items.count) items"
      }
      let after = before.flatMap { CleanupVolume.read($0.path) }
      let gain = before.flatMap { old in
        after.map { $0.available > old.available ? $0.available - old.available : 0 }
      }
      candidates.removeAll { removed.contains($0.path) }
      selected.subtract(removed)
      notes = failures + preservedScanNotes
      result = .init(
        removedCount: removed.count, skippedCount: failures.count,
        removedBytes: removedBytes, availableGain: gain)
      let removedSummary =
        removed.isEmpty
        ? "No items removed."
        : "Removed \(removed.count) \(removed.count == 1 ? "item" : "items") · \(ByteText.full(removedBytes))."
      status =
        failures.isEmpty
        ? removedSummary : removedSummary + " Kept \(failures.count). See details below."
      isCleaning = false
      activeTitle = nil
    }
  }
}
