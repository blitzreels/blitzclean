import AppKit
import Darwin
import SwiftUI
import Testing

@testable import BlitzClean

/// Writes dashboard screenshots for design review when `BLITZCLEAN_DESIGN_DIR` is set.
@MainActor
struct DesignRenderTests {
  @Test func rendersDashboardPagesWhenRequested() async throws {
    guard let output = ProcessInfo.processInfo.environment["BLITZCLEAN_DESIGN_DIR"] else { return }
    let directory = URL(fileURLWithPath: output, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

    let monitor = SystemMonitor()
    let memory = MemoryRescueModel()
    memory.refresh()
    monitor.refresh()
    for _ in 0..<40 where memory.apps.isEmpty { try await Task.sleep(for: .milliseconds(250)) }
    try await Task.sleep(for: .seconds(2))
    monitor.refresh()

    let apps = memory.apps.filter(\.isRecoveryEligible).sorted { $0.memoryBytes > $1.memoryBytes }
    let defaults = TestDefaults("design-render").defaults
    let recovery = AppRecoveryModel(driver: RenderRecoveryDriver(apps: apps), defaults: defaults)
    await recovery.scan(apps)
    if apps.count > 3 { _ = await recovery.revive(apps[3]) }
    if apps.count > 4 { _ = await recovery.revive(apps[4]) }

    let restarts = RestartReportModel()
    restarts.record([
      RestartReport(
        id: "render", date: .now.addingTimeInterval(-1_200), memoryRanOut: true,
        reason: "watchdog timeout: no checkins from watchdogd in 91 seconds",
        residentBytes: 71_000_000_000,
        top: [
          .init(name: "node", bytes: 17_500_000_000, startedBy: "Claude Code"),
          .init(name: "tsc", bytes: 15_500_000_000, startedBy: "Claude Code"),
          .init(name: "tsc", bytes: 10_700_000_000, startedBy: "Claude Code"),
        ], memoryKills: 2)
    ])
    let navigation = CleanNavigation(TestDefaults("navigation").defaults)
    let services = DashboardServices(
      recovery: recovery, permissions: PermissionsModel(), docker: DockerStorageModel(),
      folders: FolderExplorerModel(),
      launchAtLogin: LaunchAtLoginController(), updates: AppUpdateController { _ in nil },
      restarts: restarts)
    let processes = DevProcessModel()
    processes.refresh()
    for _ in 0..<40 where processes.threads.isEmpty {
      try await Task.sleep(for: .milliseconds(250))
    }
    for page in CleanPage.allCases {
      navigation.page = page
      let view = BlitzDashboardView(
        monitor: monitor, memory: memory, cleanup: QuickCleanModel(),
        storage: StorageBreakdownModel(), navigation: navigation,
        developerBrowser: DeveloperBrowserModel(), processes: processes,
        workspaces: WorkspaceController(), services: services
      )
      try await write(view, to: directory.appendingPathComponent("\(page.rawValue).png"))
    }
    try await write(
      BlitzTrayView(
        monitor: monitor, memory: memory, recovery: recovery, navigation: navigation,
        updates: AppUpdateController { _ in nil }, processes: processes),
      to: directory.appendingPathComponent("Tray.png"), size: .init(width: 340, height: 820))
    let storage = StorageBreakdownModel()
    try await write(
      CleanView(
        model: storage.clean, drives: StorageDrives.mounted(), onDeveloper: {},
        onOpen: { _ in }, onThinSnapshots: {}
      )
      .background(BlitzUI.canvasBackground).environment(\.colorScheme, .dark),
      to: directory.appendingPathComponent("Storage clean.png"), wait: .seconds(25),
      size: .init(width: 1080, height: 1300))
    try await write(
      StorageCleanupView(
        storage: storage, caches: QuickCleanModel(), docker: DockerStorageModel(),
        worktrees: .init(
          model: DeveloperBrowserModel(), processes: processes, workspaces: WorkspaceController())
      )
      .background(BlitzUI.canvasBackground).environment(\.colorScheme, .dark),
      to: directory.appendingPathComponent("Storage cleanup.png"), wait: .seconds(20),
      size: .init(width: 1080, height: 2600))
    try await write(
      DriveBreakdownView(
        model: storage.drive, worktrees: DeveloperBrowserModel(), history: storage.overview,
        startupName: "Macintosh HD", onDrive: { _ in }, onBrowse: { _ in }, onCleanup: { _ in }
      )
      .background(BlitzUI.canvasBackground).environment(\.colorScheme, .dark),
      to: directory.appendingPathComponent("Storage drive.png"),
      size: .init(width: 1080, height: 3600))
    let background = BackgroundLoadModel()
    try await write(
      BackgroundLoadSection(model: background, resources: processes.resources, onConfirm: { _ in })
        .padding(BlitzUI.pagePadding).frame(maxHeight: .infinity, alignment: .top)
        .background(BlitzUI.canvasBackground).environment(\.colorScheme, .dark),
      to: directory.appendingPathComponent("Memory background load.png"), wait: .seconds(6),
      size: .init(width: 1080, height: 900))
    try await write(
      MemoryGuardControls(model: memory).padding(BlitzUI.pagePadding)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(BlitzUI.canvasBackground).environment(\.colorScheme, .dark),
      to: directory.appendingPathComponent("Settings memory guard.png"),
      size: .init(width: 1080, height: 360))
  }

  @Test func rendersCleaningStatesWhenRequested() async throws {
    guard let output = ProcessInfo.processInfo.environment["BLITZCLEAN_DESIGN_DIR"] else { return }
    let directory = URL(fileURLWithPath: output, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let fixture = try CleanFixture()
    defer { fixture.remove() }
    try fixture.write(.init(path: "tmp/build/a.o", megabytes: 3, seed: 1, daysOld: 5))
    try fixture.age(fixture.path("tmp/build"), days: 5)
    let names = [
      "Screen Recording 2026-06-02 at 14.03.22.mov", "Client interview final cut version 3.mp4",
      "Conference talk.mov", "Old project archive.zip",
    ]
    for (index, name) in names.enumerated() {
      try fixture.write(
        .init(
          path: "Movies/" + name, megabytes: 6 - index, seed: UInt8(index + 2),
          daysOld: Double(120 + index * 200)))
    }
    let scope = fixture.scope([.temporary, .files])
    let model = CleanModel(
      .init(
        services: .init(
          scope: { _ in scope }, openPaths: { .success(.none) },
          images: { MountedImages(volumes: [:]) },
          remover: CleanRemover(openPaths: { .success(.none) }, projectReady: { _ in .ready }),
          capacity: { _ in .init(path: "/", available: 12_300_000_000, isInternal: true) },
          settle: {}, backupSnapshots: { 0 }, mayAct: { true }), record: { _ in }))
    model.scan(CleanModel.startup)
    #expect(await eventually { model.shelf.scannedAt != nil && !model.isScanning })
    model.chooseUnused(.quarter)
    let run = CleanRun(
      volume: CleanModel.startup, items: model.selectedItems, method: .permanent,
      isAutomatic: false)
    let review = CleanConfirmation(run)
    try await write(
      BlitzConfirmation(
        title: review.title, message: review.message, confirmTitle: review.confirmTitle,
        onConfirm: {}, onCancel: {}
      )
      .frame(maxHeight: .infinity, alignment: .bottom)
      .background(BlitzUI.canvasBackground).environment(\.colorScheme, .dark),
      to: directory.appendingPathComponent("Clean confirmation.png"),
      size: .init(width: 868, height: 420))
    try FileManager.default.removeItem(atPath: fixture.path("Movies/" + names[2]))
    await model.perform(run)
    let drives = StorageDrives.mounted()
    try await write(
      CleanView(
        model: model, drives: drives, onDeveloper: {}, onOpen: { _ in }, onThinSnapshots: {}
      )
      .background(BlitzUI.canvasBackground).environment(\.colorScheme, .dark),
      to: directory.appendingPathComponent("Clean result compact.png"),
      size: .init(width: 708, height: 520))
    let key = "tray.showsConnectedDrives"
    let saved = UserDefaults.standard.object(forKey: key)
    UserDefaults.standard.set(true, forKey: key)
    defer { UserDefaults.standard.set(saved, forKey: key) }
    try await write(
      ConnectedDrivesView(compact: true, open: { _ in }).padding(12)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(BlitzUI.canvasBackground).environment(\.colorScheme, .dark),
      to: directory.appendingPathComponent("Tray drives.png"), size: .init(width: 340, height: 280))
  }

  private func write(
    _ view: some View, to url: URL, wait: Duration = .seconds(2),
    size: CGSize = .init(width: 1080, height: 760)
  ) async throws {
    let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
    host.frame = NSRect(origin: .zero, size: size)
    let window = NSWindow(
      contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.appearance = NSAppearance(named: .darkAqua)
    window.contentView = host
    window.orderFrontRegardless()
    try await Task.sleep(for: wait)
    host.layoutSubtreeIfNeeded()
    let rep = try #require(
      NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
    rep.size = size
    host.cacheDisplay(in: host.bounds, to: rep)
    window.orderOut(nil)
    let data = try #require(rep.representation(using: .png, properties: [:]))
    try data.write(to: url)
  }
}

private actor RenderRecoveryDriver: AppRecoveryDriver {
  let apps: [MemoryApp]
  private var resumed: Set<Int32> = []

  init(apps: [MemoryApp]) { self.apps = apps }

  private func index(_ app: MemoryApp) -> Int { apps.firstIndex(of: app) ?? 99 }

  private func process(_ app: MemoryApp, _ state: Int32) -> RecoveryProcess {
    RecoveryProcess(
      processID: app.processID, owner: geteuid(), startSeconds: 1, startMicroseconds: 1,
      state: UInt32(state))
  }

  func resolve(_ app: MemoryApp) throws -> RecoveryTarget {
    let stopped = index(app) == 0 || index(app) == 3 || index(app) == 4
    return RecoveryTarget(app: app, process: process(app, stopped ? SSTOP : SSLEEP))
  }

  func hangReported(_ target: RecoveryTarget) -> Bool? { nil }

  func observe(_ target: RecoveryTarget) throws -> RecoveryObservation {
    let position = index(target.app)
    if position == 4, resumed.contains(target.app.processID) { throw RecoveryExit() }
    if resumed.contains(target.app.processID) {
      return RecoveryObservation(process: process(target.app, SRUN), response: .responding)
    }
    switch position {
    case 0, 3, 4:
      return RecoveryObservation(process: process(target.app, SSTOP), response: .noReply)
    case 1: return RecoveryObservation(process: process(target.app, SSLEEP), response: .noReply)
    default: return RecoveryObservation(process: process(target.app, SSLEEP), response: .responding)
    }
  }

  func resume(_ target: RecoveryTarget) { resumed.insert(target.app.processID) }

  func pause(_ duration: Duration) {}

  func crashReport(for app: MemoryApp, since: Date) -> URL? {
    URL(fileURLWithPath: "/tmp/\(app.name).ips")
  }
}
