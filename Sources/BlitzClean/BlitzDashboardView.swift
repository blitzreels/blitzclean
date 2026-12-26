import AppKit
import SwiftUI

enum CleanPage: String, CaseIterable, Identifiable {
  case overview = "Overview"
  case memory = "Memory"
  case cpu = "CPU"
  case storage = "Storage"
  case recovery = "Revive apps"
  case projects = "Projects"
  case settings = "Settings"
  var id: Self { self }
  var symbol: String {
    switch self {
    case .overview: "square.grid.2x2"
    case .memory: "memorychip"
    case .cpu: "cpu"
    case .storage: "internaldrive"
    case .recovery: "waveform.path.ecg"
    case .projects: "folder"
    case .settings: "gearshape"
    }
  }

  /// Filled glyph for the sidebar squircle.
  var tileSymbol: String {
    self == .recovery ? "waveform.path.ecg" : symbol + ".fill"
  }

  static let main: [Self] = [.overview, .memory, .cpu, .storage, .recovery, .projects]

  static func destination(for window: String) -> Self? {
    switch window {
    case "workspace": .projects
    case "storage-breakdown": .storage
    case "memory-rescue", "processes": .memory
    case "app-recovery": .recovery
    default: nil
    }
  }

  /// Pages removed in 1.0.12 open where their feature lives now.
  static func restored(_ value: String?) -> Self {
    switch value {
    case "AI workers", "Processes", "History": .memory
    case "Worktrees", "Developer storage": .storage
    case "Project folders": .settings
    default: value.flatMap(Self.init(rawValue:)) ?? .overview
    }
  }
}

enum CleanStoragePage: String, CaseIterable {
  case clean = "Clean"
  case drive = "Drives"
  case browse = "Browse"
  case developer = "Developer"

  static func restored(_ value: String?) -> Self {
    switch value {
    case "Drive", "Mac", "Inventory": .drive
    case "Dependencies": .developer
    case "Files & media", "Files": .browse
    default: value.flatMap(Self.init(rawValue:)) ?? .clean
    }
  }
}

@MainActor
extension OpenWindowAction {
  @MainActor func dashboard() {
    NSApp.setActivationPolicy(.regular)
    callAsFunction(id: "dashboard")
    NSApp.activate(ignoringOtherApps: true)
  }
}

final class CleanNavigation: ObservableObject {
  private let defaults: UserDefaults
  @Published var page: CleanPage {
    didSet { defaults.set(page.rawValue, forKey: "navigation.page") }
  }
  @Published var storagePage: CleanStoragePage {
    didSet { defaults.set(storagePage.rawValue, forKey: "navigation.storagePage") }
  }

  @Published var driveDestination: DriveDestination?

  func openDrive(_ destination: DriveDestination) {
    driveDestination = destination
    storagePage =
      switch destination.action {
      case .breakdown: .drive
      case .clean: .clean
      case .browse, .largestFiles: .browse
      }
    page = .storage
  }

  init(_ defaults: UserDefaults = .standard) {
    self.defaults = defaults
    let savedPage = defaults.string(forKey: "navigation.page")
    page = CleanPage.restored(savedPage)
    storagePage =
      savedPage == "Developer storage" || savedPage == "Worktrees"
      ? .developer : CleanStoragePage.restored(defaults.string(forKey: "navigation.storagePage"))
    defaults.set(page.rawValue, forKey: "navigation.page")
    defaults.set(storagePage.rawValue, forKey: "navigation.storagePage")
  }

  /// Opens the page that resolves the limiting resource.
  func review(_ pressure: PressureAssessment) {
    if pressure.limit == .disk {
      storagePage = .clean
      page = .storage
    } else {
      page = .projects
    }
  }
}

struct DashboardServices {
  let recovery: AppRecoveryModel
  let permissions: PermissionsModel
  let docker: DockerStorageModel
  let folders: FolderExplorerModel
  let launchAtLogin: LaunchAtLoginController
  let updates: AppUpdateController
  let restarts: RestartReportModel
}

struct BlitzDashboardView: View {
  @StateObject private var audit = DashboardAuditModel()
  @ObservedObject var monitor: SystemMonitor
  @ObservedObject var memory: MemoryRescueModel
  @ObservedObject var cleanup: QuickCleanModel
  @ObservedObject var storage: StorageBreakdownModel
  @ObservedObject var navigation: CleanNavigation
  @ObservedObject var developerBrowser: DeveloperBrowserModel
  @ObservedObject var processes: DevProcessModel
  @ObservedObject var workspaces: WorkspaceController
  let services: DashboardServices

  var body: some View {
    HStack(spacing: 0) {
      BlitzSidebar(
        navigation: navigation, recovery: services.recovery, memory: memory,
        permissions: services.permissions, monitor: monitor, processes: processes)
      Rectangle().fill(BlitzUI.separator).frame(width: 1)
      VStack(spacing: 0) {
        if navigation.page != .recovery {
          BlitzPageHeader(title: navigation.page.rawValue) {
            if navigation.page == .overview {
              Button("Clean storage", systemImage: "sparkles") {
                navigation.storagePage = .clean
                navigation.page = .storage
              }.blitzButton(.secondary)
            }
          }
          Rectangle().fill(BlitzUI.separator).frame(height: 1)
        }
        pageContent
          .id(navigation.page)
          .transition(.opacity.combined(with: .offset(y: 6)))
      }.frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.easeOut(duration: 0.16), value: navigation.page)
        .background(BlitzUI.canvasBackground)
    }
    .ignoresSafeArea(.container, edges: .top)
    .toolbar(removing: .sidebarToggle)
    .navigationTitle(AppBrand.name)
    .blitzTheme()
    .frame(minWidth: 920, minHeight: 640)
    .blitzDropdownHost()
    .task {
      monitor.refresh()
      memory.refresh()
    }
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification))
    {
      _ in
      services.permissions.refresh()
      services.recovery.refreshPermission()
      Task { await memory.configureNotifications(requestPermission: false) }
    }
  }

  @ViewBuilder private var pageContent: some View {
    switch navigation.page {
    case .overview:
      BlitzOverviewView(
        monitor: monitor, memory: memory, repeats: storage.repeats, processes: processes,
        recovery: services.recovery, navigation: navigation, cleanup: cleanup,
        history: storage.overview, storage: storage, docker: services.docker, audit: audit,
        drive: storage.drive, worktrees: developerBrowser, restarts: services.restarts)
    case .memory: MemoryControlView(monitor: monitor, model: memory, processes: processes)
    case .cpu: CPUControlView(monitor: monitor, processes: processes, memory: memory)
    case .storage:
      BlitzStorageView(
        monitor: monitor, cleanup: cleanup, storage: storage, navigation: navigation,
        docker: services.docker, folders: services.folders,
        worktrees: .init(model: developerBrowser, processes: processes, workspaces: workspaces))
    case .recovery:
      AppRecoveryView(memory: memory, model: services.recovery)
    case .projects:
      WorkspaceProjectsView(processes: processes, controller: workspaces, monitor: monitor)
    case .settings:
      BlitzSettingsView(
        memory: memory, launchAtLogin: services.launchAtLogin, storage: storage,
        recovery: services.recovery, permissions: services.permissions, updates: services.updates)
    }
  }

}

private struct BlitzSidebar: View {
  @ObservedObject var navigation: CleanNavigation
  @ObservedObject var recovery: AppRecoveryModel
  @ObservedObject var memory: MemoryRescueModel
  @ObservedObject var permissions: PermissionsModel
  @ObservedObject var monitor: SystemMonitor
  @ObservedObject var processes: DevProcessModel
  @AppStorage(PermissionSkips.key) private var skippedPermissions = ""

  private var insights: [CleanPage: SidebarInsight] {
    SidebarInsights.make(
      .init(
        snapshot: monitor.snapshot, memoryTone: memory.pressure.tone,
        leads: SidebarInsights.latestLeads(monitor.resourceSamples), pressure: processes.pressure,
        recoveryCount: recovery.attentionCount, projectProcesses: processes.processes,
        leftoverCount: processes.leftovers.count))
  }

  private var missingPermissions: Int {
    PermissionState(
      notifications: memory.notificationsAllowed, accessibility: recovery.accessibilityEnabled,
      fullDiskAccess: permissions.fullDiskAccess,
      skipped: PermissionSkips.decode(skippedPermissions)
    ).missingCount
  }

  private var selection: CleanPage { navigation.page }

  /// How full the page's resource is, for the meter under its caption.
  private func share(_ page: CleanPage) -> Double? {
    let snapshot = monitor.snapshot
    switch page {
    case .memory: return snapshot.ramTotal > 0 ? snapshot.ramUsedRatio : nil
    case .cpu: return snapshot.cpuUsage
    case .storage: return snapshot.diskTotal > 0 ? snapshot.diskUsedRatio : nil
    default: return nil
    }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      Color.clear.frame(height: BlitzUI.toolbarHeight).contentShape(Rectangle())
        .blitzWindowDrag()
      let insights = insights
      ForEach(Array(CleanPage.main.enumerated()), id: \.element) { index, page in
        item(page, shortcut: index + 1, insight: insights[page])
      }
      Spacer(minLength: 16)
      item(.settings, shortcut: nil, insight: nil)
    }
    .padding(.horizontal, 12)
    .padding(.bottom, 14)
    .frame(width: 212)
    .frame(maxHeight: .infinity, alignment: .top)
    .background(BlitzUI.panelBackground)
    .accessibilityElement(children: .contain)
    .accessibilityLabel("App navigation")
  }

  @ViewBuilder private func item(
    _ page: CleanPage, shortcut: Int?, insight: SidebarInsight?
  ) -> some View {
    let selected = selection == page
    let button = Button {
      if page == .storage { navigation.storagePage = .clean }
      navigation.page = page
    } label: {
      HStack(spacing: 10) {
        Image(systemName: selected ? page.tileSymbol : page.symbol)
          .font(.system(size: 14, weight: .regular)).frame(width: 20)
          .foregroundStyle(selected ? BlitzUI.primaryText : BlitzUI.secondaryText)
        VStack(alignment: .leading, spacing: 1) {
          Text(page.rawValue).font(BlitzType.callout).lineLimit(1)
          if let insight {
            Text(insight.text).font(BlitzType.caption).monospacedDigit().lineLimit(1)
              .foregroundStyle(BlitzUI.tertiaryText)
              .contentTransition(.numericText())
            if let share = share(page) {
              BlitzMeter(fraction: share, tone: insight.tone, height: 3)
                .padding(.top, 3)
                .opacity(selected ? 1 : 0.75)
            }
          }
        }
        Spacer(minLength: 4)
        if insight?.needsAttention == true {
          Circle().fill(insight?.tone.color ?? BlitzUI.warning).frame(width: 6, height: 6)
            .accessibilityHidden(true)
        }
        if page == .settings, missingPermissions > 0 {
          BlitzCountBadge(
            count: missingPermissions, label: "\(missingPermissions) permissions to allow")
        }
      }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, insight == nil ? 0 : 3)
    }
    .blitzButton(selected ? .secondary : .quiet)
    .accessibilityValue(insight?.text ?? "")
    .accessibilityAddTraits(selected ? .isSelected : [])
    if let shortcut {
      button.keyboardShortcut(KeyEquivalent(Character("\(shortcut)")), modifiers: .command)
        .help("\(page.rawValue) · ⌘\(shortcut)")
    } else {
      button.help(page.rawValue)
    }
  }
}

struct AppMemoryIcon: View {
  let app: MemoryApp
  var body: some View {
    ApplicationIcon(source: .file(app.bundleURL.path), size: 28, fallback: "app")
  }
}
