import Foundation

struct CleanServices: Sendable {
  struct ScopeRequest: Sendable {
    let volume: String
    let openApps: [String: String]
  }

  let scope: @Sendable (ScopeRequest) -> CleanScope
  let openPaths: @Sendable () -> Result<OpenPaths, CommandReadError>
  let images: @Sendable () -> MountedImages
  let remover: CleanRemover
  let capacity: @Sendable (String) -> CleanupVolume?
  let settle: @Sendable () async -> Void
  let backupSnapshots: @Sendable () -> Int
  let mayAct: @MainActor @Sendable () -> Bool

  static let system = Self(
    scope: { request in
      request.volume == "/"
        ? .startup(openApps: request.openApps) : .external(request.volume)
    },
    openPaths: OpenPaths.read, images: MountedImages.read, remover: .system,
    capacity: { CleanupVolume.read($0 == "/" ? NSHomeDirectory() : $0) },
    settle: { try? await Task.sleep(for: .seconds(2)) },
    backupSnapshots: { (try? SystemSnapshots.read().get())?.timeMachineCount ?? 0 },
    mayAct: { ActingCopy.current })
}

struct CleanShelf {
  private(set) var sources: [CleanSource] = []
  private(set) var pending: Set<CleanSource> = []
  private(set) var items: [CleanItem] = []
  private(set) var scannedAt: Date?
  private var found: [CleanSource: [CleanItem]] = [:]
  private var notes: [CleanSource: String] = [:]
  private var complete: Set<CleanSource> = []

  var notices: [String] { CleanSource.allCases.compactMap { notes[$0] } }
  var isComplete: Bool { !sources.isEmpty && complete.isSuperset(of: sources) }

  func isChecking(_ category: CleanCategory) -> Bool {
    sources.isEmpty || !category.sources.intersection(sources).isSubset(of: complete)
  }

  func isBlocked(_ category: CleanCategory) -> Bool {
    category.sources.contains { notes[$0] != nil }
  }

  func hasFinished(_ source: CleanSource) -> Bool { complete.contains(source) }

  func covers(_ category: CleanCategory) -> Bool {
    sources.isEmpty || !category.sources.isDisjoint(with: sources)
  }

  mutating func begin(_ scan: CleanScan) {
    sources = scan.all
    pending = Set(scan.sources)
  }

  mutating func apply(_ findings: CleanFindings) {
    guard findings.finished || !complete.contains(findings.source) else { return }
    found[findings.source] = findings.items
    if findings.finished {
      notes[findings.source] = findings.notice
      complete.insert(findings.source)
      pending.remove(findings.source)
      if isComplete, pending.isEmpty { scannedAt = .now }
    }
    rebuild()
  }

  mutating func remove(_ paths: Set<String>) {
    for (source, items) in found { found[source] = items.filter { !paths.contains($0.path) } }
    rebuild()
  }

  mutating func stop() { pending = [] }

  mutating func expire() { scannedAt = nil }

  private mutating func rebuild() {
    let all = found.values.flatMap { $0 }
    let paths = Set(all.map(\.path))
    items = all.filter { !Self.isNested(.init(path: $0.path, others: paths)) }
      .sorted { $0.bytes != $1.bytes ? $0.bytes > $1.bytes : $0.path < $1.path }
  }

  private struct Nesting {
    let path: String
    let others: Set<String>
  }

  private static func isNested(_ input: Nesting) -> Bool {
    var path = input.path[...]
    while let slash = path.lastIndex(of: "/"), slash > path.startIndex {
      path = path[..<slash]
      if input.others.contains(String(path)) { return true }
    }
    return false
  }
}

struct CleanScan {
  let all: [CleanSource]
  let sources: [CleanSource]
}

struct CleanSelection: Equatable {
  struct Input {
    let items: [CleanItem]
    let choices: [String: Bool]
  }

  let paths: Set<String>
  let blockers: [String: String]
  let bytes: UInt64

  static let empty = Self(.init(items: [], choices: [:]))

  init(_ input: Input) {
    let wanted = input.items.filter {
      $0.held == nil && (input.choices[$0.path] ?? $0.preselected)
    }
    var blockers: [String: String] = [:]
    for item in input.items where !item.backing.files.isEmpty {
      if let other = wanted.first(where: item.dependsOn) { blockers[item.path] = other.name }
    }
    let kept = wanted.filter { blockers[$0.path] == nil }
    self.blockers = blockers
    paths = Set(kept.map(\.path))
    bytes = kept.reduce(0) { $0 + $1.bytes }
  }

  func contains(_ item: CleanItem) -> Bool { paths.contains(item.path) }

  func reason(_ item: CleanItem) -> String? {
    item.held ?? blockers[item.path].map { "Kept while “\($0)” is selected" }
  }
}

struct CleanReport: Identifiable, Sendable {
  let id: UUID
  let outcome: CleanOutcome
  let before: UInt64
  let after: UInt64
  let backupSnapshots: Int
  let isAutomatic: Bool
  let restored: Int?

  var canUndo: Bool { restored == nil && !outcome.trashed.isEmpty }

  func undone(_ restored: Int) -> Self {
    .init(
      id: id, outcome: outcome, before: before, after: after, backupSnapshots: backupSnapshots,
      isAutomatic: isAutomatic, restored: restored)
  }

  var isShort: Bool {
    let freed = after > before ? after - before : 0
    return outcome.method == .permanent && outcome.removedBytes >= 1_000_000_000
      && freed < outcome.removedBytes / 2
  }

  var isHeldBySnapshots: Bool { isShort && backupSnapshots > 0 }

  var title: String {
    if let restored { return "Put back \(restored) of \(outcome.trashed.count)" }
    let count = outcome.removed.count
    guard count > 0 else {
      return outcome.method == .permanent ? "Nothing was deleted" : "Nothing was moved"
    }
    let items = "\(count.formatted()) \(count == 1 ? "item" : "items")"
    let size = ByteText.full(outcome.removedBytes)
    return outcome.method == .permanent
      ? "Deleted \(items) · \(size)" : "Moved \(items) to the Trash · \(size)"
  }

  var detail: String {
    if let restored {
      return restored == outcome.trashed.count
        ? "Everything is where it was."
        : "Something new uses the other names. Those items are still in the Trash."
    }
    guard !outcome.removed.isEmpty else {
      return "Free space is still \(ByteText.compact(after))."
    }
    guard outcome.method == .permanent else {
      return "The space comes back when you empty the Trash."
    }
    let rounded = (before: ByteText.compact(before), after: ByteText.compact(after))
    let shown =
      rounded.before == rounded.after
      ? (before: ByteText.full(before), after: ByteText.full(after)) : rounded
    let change: String
    if shown.before == shown.after {
      change = "Free space is \(shown.after)."
    } else if after > before {
      change = "Free space went from \(shown.before) to \(shown.after)."
    } else {
      change = "Free space is \(shown.after), it was \(shown.before)."
    }
    if isHeldBySnapshots {
      return change + " Time Machine snapshots on this Mac still hold the deleted files."
    }
    return isShort ? change + " Other apps wrote new data at the same time." : change
  }
}

struct CleanRun {
  let volume: String
  let items: [CleanItem]
  let method: RemovalGate.Method
  let isAutomatic: Bool
}

struct CleanAmount: Equatable {
  let category: CleanCategory
  let count: Int
  let bytes: UInt64
}

struct CleanSummary: Equatable {
  let ready: [CleanAmount]
  let personalBytes: UInt64
  let isChecking: Bool

  static let none = Self(ready: [], personalBytes: 0, isChecking: false)

  var readyBytes: UInt64 { ready.reduce(0) { $0 + $1.bytes } }
}

@MainActor
final class CleanModel: ObservableObject {
  nonisolated static let startup = "/"
  nonisolated static let automaticKey = "clean.automatic"
  private static let freshFor: TimeInterval = 10 * 60
  private static let automaticEvery: TimeInterval = 30 * 60

  @Published private(set) var volume = startup
  @Published private(set) var shelves: [String: CleanShelf] = [:]
  @Published private(set) var selection = CleanSelection.empty
  @Published private(set) var isScanning = false
  @Published private(set) var progress: CleanProgress?
  @Published private(set) var report: CleanReport?
  @Published private(set) var isStopping = false

  private let services: CleanServices
  private let checks = CleanContentChecks()
  private let record: (CleanupWin) -> Void
  private var choices: [String: Bool] = [:]
  private var scanTask: Task<Void, Never>?
  private var removal: Task<CleanOutcome, Never>?
  private var lastAutomatic = Date.distantPast

  struct Dependencies {
    let services: CleanServices
    let record: (CleanupWin) -> Void
  }

  init(_ dependencies: Dependencies) {
    services = dependencies.services
    record = dependencies.record
  }

  var shelf: CleanShelf { shelves[volume] ?? CleanShelf() }
  var isBusy: Bool { progress != nil }

  func items(_ category: CleanCategory) -> [CleanItem] {
    shelf.items.filter { $0.category == category }
  }

  var selectedItems: [CleanItem] { shelf.items.filter(selection.contains) }

  var summary: CleanSummary {
    let shelf = shelves[Self.startup] ?? CleanShelf()
    let ready = readyItems(shelf)
    return .init(
      ready: CleanCategory.safe.compactMap { category in
        let items = ready.filter { $0.category == category }
        guard !items.isEmpty else { return nil }
        return .init(
          category: category, count: items.count, bytes: items.reduce(0) { $0 + $1.bytes })
      },
      personalBytes: shelf.items.filter { $0.category.isPersonal && $0.held == nil }
        .reduce(0) { $0 + $1.bytes },
      isChecking: !shelf.isComplete)
  }

  var readyItems: [CleanItem] { readyItems(shelves[Self.startup] ?? CleanShelf()) }

  private func readyItems(_ shelf: CleanShelf) -> [CleanItem] {
    shelf.items.filter { !$0.category.isPersonal && $0.preselected }
  }

  func show(_ volume: String) {
    guard volume != self.volume, !isBusy else { return }
    self.volume = volume
    report = nil
    reselect()
    scanIfNeeded(volume)
  }

  // MARK: Selection

  struct Choice {
    let items: [CleanItem]
    let isSelected: Bool
  }

  func choose(_ choice: Choice) {
    guard !isBusy else { return }
    for item in choice.items where item.held == nil { choices[item.path] = choice.isSelected }
    reselect()
  }

  func chooseUnused(_ age: CleanAge) {
    guard !isBusy else { return }
    for item in shelf.items where item.category.isPersonal && item.held == nil {
      choices[item.path] = !item.needsOwnChoice && age.covers(.init(item: item, now: .now))
    }
    reselect()
  }

  func clearPersonal() {
    choose(.init(items: shelf.items.filter { $0.category.isPersonal }, isSelected: false))
  }

  func matches(_ age: CleanAge) -> Bool {
    let personal = shelf.items.filter { $0.category.isPersonal && $0.held == nil }
    let aged = personal.filter {
      !$0.needsOwnChoice && age.covers(.init(item: $0, now: .now))
    }
    return !aged.isEmpty
      && Set(aged.map(\.path)) == Set(personal.filter(selection.contains).map(\.path))
  }

  func keep(_ item: CleanItem) {
    guard !isBusy else { return }
    DriveKeptFolders.keep(item.path)
    edit(volume) { $0.remove([item.path]) }
  }

  private func reselect() {
    let next = CleanSelection(.init(items: shelf.items, choices: choices))
    if next != selection { selection = next }
  }

  private func edit(_ volume: String, _ change: (inout CleanShelf) -> Void) {
    var shelf = shelves[volume] ?? CleanShelf()
    change(&shelf)
    shelves[volume] = shelf
    if volume == self.volume { reselect() }
  }

  // MARK: Scanning

  func scanIfNeeded(_ volume: String) {
    if let date = shelves[volume]?.scannedAt, Date.now.timeIntervalSince(date) < Self.freshFor {
      return
    }
    scan(volume)
  }

  func scan(_ volume: String) {
    guard !isBusy else { return }
    scanTask?.cancel()
    scanTask = Task { await scan(.init(volume: volume, only: nil)) }
  }

  func cancelScan() {
    scanTask?.cancel()
    scanTask = nil
    isScanning = false
    for volume in shelves.keys { shelves[volume]?.stop() }
  }

  private struct ScanRequest {
    let volume: String
    let only: Set<CleanSource>?
  }

  private struct Prepared: Sendable {
    let scanner: CleanScanner
    let sources: [CleanSource]
  }

  private func scan(_ request: ScanRequest) async {
    isScanning = true
    let services = services
    let checks = checks
    let openApps = CleanScope.runningApps()
    DriveKeptFolders.adoptEarlierChoices()
    let scanner = await Task.detached(priority: .userInitiated) {
      CleanScanner(
        scope: services.scope(.init(volume: request.volume, openApps: openApps)),
        open: (try? services.openPaths().get()) ?? .none, images: services.images(),
        checks: checks)
    }.value
    guard !Task.isCancelled else { return }
    let all = scanner.scope.sources
    let sources = all.filter { request.only?.contains($0) ?? true }
    edit(request.volume) { $0.begin(.init(all: all, sources: sources)) }
    for await findings in Self.findings(.init(scanner: scanner, sources: sources)) {
      guard !Task.isCancelled else { return }
      edit(request.volume) { $0.apply(findings) }
    }
    guard !Task.isCancelled else { return }
    isScanning = false
  }

  private nonisolated static func findings(_ prepared: Prepared) -> AsyncStream<CleanFindings> {
    AsyncStream { continuation in
      let work = Task.detached(priority: .utility) {
        await withTaskGroup(of: Void.self) { group in
          for source in prepared.sources {
            group.addTask { prepared.scanner.scan(source) { continuation.yield($0) } }
          }
        }
        continuation.finish()
      }
      continuation.onTermination = { _ in work.cancel() }
    }
  }

  // MARK: Removing

  func clean(_ run: CleanRun) {
    guard !isBusy, !run.items.isEmpty else { return }
    Task { await perform(run) }
  }

  func stop() {
    guard let removal else { return }
    isStopping = true
    removal.cancel()
  }

  func dismissReport() { report = nil }

  func undo(_ report: CleanReport) {
    guard !isBusy, self.report?.id == report.id, report.canUndo else { return }
    let restored = PersonalTrash.restore(report.outcome.trashed)
    self.report = report.undone(restored)
    scan(volume)
  }

  @discardableResult
  func perform(_ run: CleanRun) async -> CleanReport? {
    guard !isBusy, let first = run.items.first else { return nil }
    let volume = run.volume
    cancelScan()
    report = nil
    progress = .init(
      current: first.name, done: 0, total: run.items.count, deletedBytes: 0,
      totalBytes: run.items.reduce(0) { $0 + $1.bytes })
    let services = services
    let before = services.capacity(volume)
    let (updates, continuation) = AsyncStream.makeStream(
      of: CleanProgress.self, bufferingPolicy: .bufferingNewest(1))
    let removal = Task.detached(priority: .userInitiated) {
      defer { continuation.finish() }
      return services.remover.run(
        .init(items: run.items, method: run.method, progress: { continuation.yield($0) }))
    }
    self.removal = removal
    for await update in updates { progress = update }
    let outcome = await removal.value
    await services.settle()
    let after = services.capacity(volume)
    log(.init(outcome: outcome, before: before, after: after))
    let snapshots = await Task.detached(priority: .utility) {
      volume == Self.startup ? services.backupSnapshots() : 0
    }.value
    let report = CleanReport(
      id: UUID(), outcome: outcome, before: before?.available ?? 0, after: after?.available ?? 0,
      backupSnapshots: snapshots, isAutomatic: run.isAutomatic, restored: nil)
    for item in outcome.removed { choices[item.path] = nil }
    self.removal = nil
    isStopping = false
    progress = nil
    self.report = report
    edit(volume) {
      $0.remove(Set(outcome.removed.map(\.path)))
      $0.expire()
    }
    scanTask = Task {
      await scan(.init(volume: volume, only: affected(.init(outcome: outcome, volume: volume))))
    }
    return report
  }

  private struct Aftermath {
    let outcome: CleanOutcome
    let volume: String
  }

  private func affected(_ input: Aftermath) -> Set<CleanSource> {
    let outcome = input.outcome
    let shelf = shelves[input.volume] ?? CleanShelf()
    let touched = Set(
      (outcome.removed + outcome.kept.map(\.item)).flatMap { $0.category.sources })
    let unfinished = shelf.sources.filter { !shelf.hasFinished($0) }
    return touched.subtracting(outcome.kept.isEmpty ? [.projects] : []).union(unfinished)
      .union(outcome.method == .trash ? [.trash] : [])
  }

  private struct Finished {
    let outcome: CleanOutcome
    let before: CleanupVolume?
    let after: CleanupVolume?
  }

  private func log(_ finished: Finished) {
    let removed = finished.outcome.removed
    guard !removed.isEmpty else { return }
    let verb = finished.outcome.method == .permanent ? "Deleted" : "Moved to Trash"
    let what =
      removed.count == 1
      ? removed[0].name
      : CleanCategory.allCases.filter { category in removed.contains { $0.category == category } }
        .map(\.title).joined(separator: ", ")
    record(
      .init(
        id: UUID().uuidString, date: .now, title: "\(verb) · \(what)", paths: removed.map(\.path),
        before: finished.before, after: finished.after, bytes: finished.outcome.removedBytes))
  }

  // MARK: Automatic cleaning

  func watchFreeSpace(_ announce: @escaping (CleanReport) async -> Void) async {
    while !Task.isCancelled {
      if UserDefaults.standard.bool(forKey: Self.automaticKey), let report = await cleanWhenLow() {
        await announce(report)
      }
      try? await Task.sleep(for: .seconds(5 * 60))
    }
  }

  func cleanWhenLow() async -> CleanReport? {
    guard services.mayAct(), !isBusy, !isScanning,
      Date.now.timeIntervalSince(lastAutomatic) >= Self.automaticEvery,
      let capacity = services.capacity(Self.startup),
      DiskSpacePolicy.risk(capacity.available) != .normal
    else { return nil }
    lastAutomatic = .now
    await scan(.init(volume: Self.startup, only: CleanSource.automatic))
    let items = readyItems.filter { CleanCategory.automatic.contains($0.category) }
    guard !items.isEmpty else { return nil }
    return await perform(
      .init(volume: Self.startup, items: items, method: .permanent, isAutomatic: true))
  }
}
