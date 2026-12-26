import AppKit
import SwiftUI

struct BlitzCleanApp: App {
  @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
  @StateObject private var monitor = SystemMonitor()
  @StateObject private var launchAtLogin = LaunchAtLoginController()
  @StateObject private var storageBreakdown = StorageBreakdownModel()
  @StateObject private var dockerStorage = DockerStorageModel()
  @StateObject private var memoryRescue = MemoryRescueModel()
  @StateObject private var permissions = PermissionsModel()
  @StateObject private var devProcesses = DevProcessModel()
  @StateObject private var folderExplorer = FolderExplorerModel()
  @StateObject private var workspaces = WorkspaceController()
  @StateObject private var developerBrowser = DeveloperBrowserModel()

  @StateObject private var quickClean = QuickCleanModel()
  @StateObject private var cleanNavigation = CleanNavigation()

  var body: some Scene {
    MenuBarExtra {
      BlitzTrayView(
        monitor: monitor, memory: memoryRescue, recovery: appDelegate.recovery,
        navigation: cleanNavigation, updates: appDelegate.updates, processes: devProcesses)
    } label: {
      MenuBarHealthLabel(
        snapshot: monitor.snapshot, risk: max(memoryRescue.risk, memoryRescue.capacity.risk),
        updates: appDelegate.updates
      )
      .environmentObject(cleanNavigation)
      .task { await storageBreakdown.clean.watchFreeSpace(memoryRescue.announce) }
      .onReceive(devProcesses.$threads) { threads in
        memoryRescue.noteAgents(
          .make(
            .init(
              agents: threads, availableBytes: monitor.snapshot.ramAvailable,
              pressure: devProcesses.pressure.risk)))
      }
    }
    .menuBarExtraStyle(.window)

    Window(AppBrand.name, id: "dashboard") {
      DashboardWindowContent {
        BlitzDashboardView(
          monitor: monitor, memory: memoryRescue, cleanup: quickClean,
          storage: storageBreakdown, navigation: cleanNavigation,
          developerBrowser: developerBrowser, processes: devProcesses, workspaces: workspaces,
          services: .init(
            recovery: appDelegate.recovery, permissions: permissions, docker: dockerStorage,
            folders: folderExplorer,
            launchAtLogin: launchAtLogin, updates: appDelegate.updates,
            restarts: appDelegate.restarts)
        )
      }
    }
    .windowStyle(.hiddenTitleBar)
    .defaultSize(width: 1080, height: 820)
    .opensOnlyOnRequest()
    .commands {
      CommandGroup(replacing: .sidebar) {}
      CommandGroup(replacing: .appTermination) {
        Button("Close dashboard") { NSApp.terminate(nil) }.keyboardShortcut("q")
      }
      CommandGroup(replacing: .newItem) {
        Button("Open BlitzClean") {
          NotificationCenter.default.post(name: .openWorkspace, object: nil)
        }.keyboardShortcut("0")
      }
      CommandGroup(replacing: .appSettings) {
        Button("Settings…") {
          cleanNavigation.page = .settings
          NotificationCenter.default.post(name: .openWorkspace, object: nil)
        }.keyboardShortcut(",")
      }
      CommandMenu("Tools") {
        Button("Emergency controls…") { EmergencyControlsLauncher.open() }
          .keyboardShortcut("r", modifiers: [.control, .option, .command])
        Button("Revive frozen app…") {
          NotificationCenter.default.post(name: .openAppRecovery, object: nil)
        }.keyboardShortcut("r", modifiers: [.command, .shift])
      }
    }

  }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
  let recovery = AppRecoveryModel()
  let updates = AppUpdateController()
  /// Created at launch: macOS deletes panic reports within about half an hour of a restart.
  let restarts = RestartReportModel()

  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    guard
      AppQuitPolicy.keepsMonitoring(
        .init(
          explicitStop: AppLifetime.explicitStop,
          event: NSAppleEventManager.shared().currentAppleEvent))
    else { return .terminateNow }
    AppLifetime.closeDashboard(sender)
    return .terminateCancel
  }

  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    false
  }

  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  {
    NotificationCenter.default.post(name: .openWorkspace, object: nil)
    return true
  }

  func applicationShouldSaveSecureApplicationState(_ app: NSApplication) -> Bool {
    false
  }

  func applicationShouldRestoreSecureApplicationState(_ app: NSApplication) -> Bool {
    false
  }

  func applicationDidFinishLaunching(_ notification: Notification) {
    NSApp.appearance = NSAppearance(named: .darkAqua)
    Task { await recovery.monitorRunningApps() }
    updates.start()
    EmergencyControlsLauncher.start()
  }
}

extension Scene {
  fileprivate func opensOnlyOnRequest() -> some Scene {
    if #available(macOS 15.0, *) {
      return SceneBuilder.buildOptional(
        SceneBuilder.buildLimitedAvailability(
          defaultLaunchBehavior(.suppressed).restorationBehavior(.disabled)))
    } else {
      return SceneBuilder.buildOptional(SceneBuilder.buildLimitedAvailability(self))
    }
  }
}

struct InitialWindowRequest {
  private var pending: String?

  init(_ arguments: [String]) {
    if arguments.contains("--workspace") {
      pending = "workspace"
    } else if arguments.contains("--storage") {
      pending = "storage-breakdown"
    } else if arguments.contains("--memory-rescue") {
      pending = "memory-rescue"
    } else if arguments.contains("--app-recovery") {
      pending = "app-recovery"
    } else if !arguments.contains("--background") {
      pending = "dashboard"
    }
  }

  mutating func consume() -> String? {
    defer { pending = nil }
    return pending
  }
}

@MainActor
enum AppLaunch {
  static var initialWindow = InitialWindowRequest(CommandLine.arguments)
}
