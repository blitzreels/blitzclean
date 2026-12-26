import Foundation
import Testing

@testable import BlitzClean

@MainActor
struct CleanModelTests {
  private final class Log {
    var wins: [CleanupWin] = []
  }

  private struct Setup {
    let fixture: CleanFixture
    let sources: Set<CleanSource>
    var free: UInt64 = 10_000_000_000
    var mayAct = true
  }

  private func model(_ setup: Setup, log: Log) -> CleanModel {
    let scope = setup.fixture.scope(setup.sources)
    let free = setup.free
    let mayAct = setup.mayAct
    return CleanModel(
      .init(
        services: .init(
          scope: { _ in scope }, openPaths: { .success(.none) },
          images: { MountedImages(volumes: [:]) },
          remover: CleanRemover(
            openPaths: { .success(.none) }, projectReady: { _ in .ready }),
          capacity: { _ in .init(path: "/", available: free, isInternal: true) }, settle: {},
          backupSnapshots: { 0 }, mayAct: { mayAct }), record: { log.wins.append($0) }))
  }

  private func scanned(_ model: CleanModel) async {
    model.scan(CleanModel.startup)
    #expect(await eventually { model.shelf.scannedAt != nil && !model.isScanning })
  }

  private func item(_ model: CleanModel, _ name: String) throws -> CleanItem {
    try #require(model.shelf.items.first { $0.name == name })
  }

  @Test func onlyLeftoversAreSelectedUntilAnAgeIsPicked() async throws {
    let fixture = try CleanFixture()
    defer { fixture.remove() }
    try fixture.write(.init(path: "tmp/build/a.o", megabytes: 2, seed: 1, daysOld: 5))
    try fixture.write(.init(path: "Movies/old.mov", megabytes: 3, seed: 2, daysOld: 100))
    try fixture.write(.init(path: "Movies/new.mov", megabytes: 3, seed: 3, daysOld: 10))
    try fixture.age(fixture.path("tmp/build"), days: 5)
    let model = model(.init(fixture: fixture, sources: [.temporary, .files]), log: Log())
    await scanned(model)
    #expect(model.selectedItems.map(\.name) == ["build"])
    model.chooseUnused(.quarter)
    #expect(Set(model.selectedItems.map(\.name)) == ["build", "old.mov"])
    #expect(model.matches(.quarter))
    #expect(!model.matches(.month) || model.matches(.quarter))
    model.clearPersonal()
    #expect(model.selectedItems.map(\.name) == ["build"])
    #expect(model.selection.bytes == model.selectedItems[0].bytes)
  }

  @Test func choicesSurviveARescan() async throws {
    let fixture = try CleanFixture()
    defer { fixture.remove() }
    try fixture.write(.init(path: "Movies/old.mov", megabytes: 3, seed: 2, daysOld: 100))
    let model = model(.init(fixture: fixture, sources: [.files]), log: Log())
    await scanned(model)
    model.choose(.init(items: [try item(model, "old.mov")], isSelected: true))
    let first = model.shelf.scannedAt
    model.scan(CleanModel.startup)
    #expect(await eventually { model.shelf.scannedAt != first && !model.isScanning })
    #expect(model.selectedItems.map(\.name) == ["old.mov"])
  }

  @Test func aCopyAndItsOriginalAreNeverSelectedTogether() async throws {
    let fixture = try CleanFixture()
    defer { fixture.remove() }
    try fixture.write(.init(path: "Downloads/clip.mov", megabytes: 3, seed: 2, daysOld: 9))
    try fixture.write(.init(path: "Downloads/clip (1).mov", megabytes: 3, seed: 2, daysOld: 8))
    let model = model(.init(fixture: fixture, sources: [.downloads]), log: Log())
    await scanned(model)
    let copy = try #require(model.items(.duplicates).first)
    let original = try #require(model.items(.videos).first)
    #expect(model.selection.contains(copy))
    model.choose(.init(items: [original], isSelected: true))
    #expect(model.selection.paths == [original.path])
    #expect(model.selection.reason(copy)?.contains(original.name) == true)
  }

  @Test func deletingRemovesFilesAndLogsOneMeasuredResult() async throws {
    let fixture = try CleanFixture()
    defer { fixture.remove() }
    let video = try fixture.write(
      .init(path: "Movies/old.mov", megabytes: 3, seed: 2, daysOld: 100))
    let log = Log()
    let model = model(.init(fixture: fixture, sources: [.files]), log: log)
    await scanned(model)
    let items = [try item(model, "old.mov")]
    let report = try #require(
      await model.perform(
        .init(
          volume: CleanModel.startup, items: items, method: .permanent, isAutomatic: false)))
    #expect(!FileManager.default.fileExists(atPath: video))
    #expect(report.outcome.removed.map(\.path) == [video])
    #expect(report.title.hasPrefix("Deleted 1 item"))
    #expect(!report.canUndo)
    #expect(model.shelf.items.isEmpty)
    #expect(model.selection.bytes == 0)
    #expect(log.wins.count == 1)
    #expect(log.wins.first?.paths == [video])
    #expect(log.wins.first?.before != nil)
    #expect(!model.isBusy)
  }

  @Test func automaticCleaningTouchesOnlyRebuildableThingsWhenDiskIsLow() async throws {
    let fixture = try CleanFixture()
    defer { fixture.remove() }
    try fixture.write(.init(path: "tmp/build/a.o", megabytes: 2, seed: 1, daysOld: 5))
    try fixture.age(fixture.path("tmp/build"), days: 5)
    let trashed = try fixture.write(
      .init(path: "Trash/old.zip", megabytes: 2, seed: 4, daysOld: 5))
    let video = try fixture.write(
      .init(path: "Movies/old.mov", megabytes: 3, seed: 2, daysOld: 400))
    let sources: Set<CleanSource> = [.temporary, .files, .trash]
    let healthy = model(
      .init(fixture: fixture, sources: sources, free: 90_000_000_000), log: Log())
    #expect(await healthy.cleanWhenLow() == nil)
    let watching = model(.init(fixture: fixture, sources: sources, mayAct: false), log: Log())
    #expect(await watching.cleanWhenLow() == nil)
    let low = model(.init(fixture: fixture, sources: sources), log: Log())
    let report = try #require(await low.cleanWhenLow())
    #expect(report.isAutomatic)
    #expect(report.outcome.removed.map(\.name) == ["build"])
    #expect(FileManager.default.fileExists(atPath: video))
    #expect(FileManager.default.fileExists(atPath: trashed))
    #expect(await low.cleanWhenLow() == nil)
  }

  private struct ReportFixture {
    let freed: UInt64
    let deleted: UInt64
    let snapshots: Int
  }

  private func report(_ input: ReportFixture) -> CleanReport {
    let item = CleanItem(
      path: "/fixture/a.mov", category: .videos, name: "a.mov", note: "", bytes: input.deleted,
      lastUsed: .distantPast, isFolder: false,
      stamp: .init(identity: .init(device: 1, inode: 1), logicalBytes: 1, newest: .distantPast),
      backing: .none, preselected: false, needsOwnChoice: false, held: nil, removal: .path)
    return .init(
      id: UUID(),
      outcome: .init(removed: [item], kept: [], trashed: [], method: .permanent),
      before: 10_000_000_000, after: 10_000_000_000 + input.freed,
      backupSnapshots: input.snapshots, isAutomatic: false, restored: nil)
  }

  @Test func resultSaysWhenTheSpaceDidNotComeBack() {
    let gigabyte: UInt64 = 1_000_000_000
    let good = report(.init(freed: 5 * gigabyte, deleted: 5 * gigabyte, snapshots: 3))
    #expect(good.detail == "Free space went from 10 GB to 15 GB.")
    #expect(!good.isHeldBySnapshots)
    let held = report(.init(freed: gigabyte, deleted: 5 * gigabyte, snapshots: 3))
    #expect(held.isHeldBySnapshots)
    #expect(held.detail.contains("Time Machine"))
    let refilled = report(.init(freed: gigabyte, deleted: 5 * gigabyte, snapshots: 0))
    #expect(refilled.detail.contains("Other apps wrote new data"))
  }

  @Test func confirmationNamesEachPersonalFileAndGroupsLeftovers() async throws {
    let fixture = try CleanFixture()
    defer { fixture.remove() }
    try fixture.write(.init(path: "tmp/build/a.o", megabytes: 2, seed: 1, daysOld: 5))
    try fixture.age(fixture.path("tmp/build"), days: 5)
    try fixture.write(.init(path: "Movies/old.mov", megabytes: 3, seed: 2, daysOld: 100))
    let model = model(.init(fixture: fixture, sources: [.temporary, .files]), log: Log())
    await scanned(model)
    let review = CleanConfirmation(
      .init(
        volume: CleanModel.startup, items: model.shelf.items, method: .permanent,
        isAutomatic: false))
    let content = ConfirmationContent.parse(review.message)
    #expect(review.title == "Delete 2 items?")
    #expect(content.items.map(\.name) == ["old.mov", "Temporary files (1)"])
    #expect(content.note.contains("can't be undone"))
  }

  /// Trashes, restores, then deletes one real file named by the caller, through the services the app uses.
  @Test func deletesTheRequestedFileOnThisMac() async throws {
    let environment = ProcessInfo.processInfo.environment
    guard let path = environment["BLITZCLEAN_LIVE_DELETE"],
      let volume = environment["BLITZCLEAN_LIVE_VOLUME"]
    else { return }
    let log = Log()
    let model = CleanModel(.init(services: .system, record: { log.wins.append($0) }))
    func requested() -> [CleanItem] { model.shelf.items.filter { $0.path == path } }
    func found() async -> Bool {
      for _ in 0..<600 where requested().isEmpty { try? await Task.sleep(for: .milliseconds(100)) }
      return requested().count == 1
    }
    if volume == CleanModel.startup { model.scan(volume) } else { model.show(volume) }
    #expect(await found())
    #expect(!model.selection.contains(try #require(requested().first)))
    for method in [RemovalGate.Method.trash, .permanent] {
      let start = Date.now
      let report = try #require(
        await model.perform(
          .init(volume: volume, items: requested(), method: method, isAutomatic: false)))
      #expect(report.outcome.removed.map(\.path) == [path])
      #expect(!FileManager.default.fileExists(atPath: path))
      print(
        "LIVE \(method): \(report.title) | \(report.detail) | free \(report.before) -> \(report.after) | kept \(report.outcome.kept.map(\.reason)) | \(Date.now.timeIntervalSince(start)) s"
      )
      guard method == .trash else { continue }
      model.undo(report)
      #expect(FileManager.default.fileExists(atPath: path))
      print("LIVE undo: \(model.report?.title ?? "") | \(model.report?.detail ?? "")")
      #expect(await found())
    }
    #expect(log.wins.count == 2)
    model.cancelScan()
  }
}
