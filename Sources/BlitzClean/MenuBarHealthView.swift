import AppKit
import SwiftUI

enum MenuBarPreferenceKey {
  static let showHealth = "menuBar.showHealth"
  static let showCPU = "menuBar.showCPU"
  static let showMemory = "menuBar.showMemory"
  static let showDisk = "menuBar.showDisk"
  static let memoryDisplay = "menuBar.memoryDisplay"
}

enum MenuBarMemoryDisplay: String, CaseIterable {
  case available = "available"
  case used = "used"
  case percentage = "percentage"

  var label: String {
    switch self {
    case .available: "Available GB"
    case .used: "Used GB"
    case .percentage: "Used %"
    }
  }

  var title: String {
    switch self {
    case .available: "RAM available"
    case .used, .percentage: "RAM used"
    }
  }

  func value(_ snapshot: SystemSnapshot) -> String {
    guard snapshot.ramTotal > 0 else { return "—" }
    switch self {
    case .available: return ByteText.compact(min(snapshot.ramAvailable, snapshot.ramTotal))
    case .used: return ByteText.compact(snapshot.ramUsed)
    case .percentage: return PercentText.make(snapshot.ramUsedRatio)
    }
  }

  func menuValue(_ snapshot: SystemSnapshot) -> String {
    guard snapshot.ramTotal > 0 else { return "—" }
    let suffix = self == .available ? " free" : self == .used ? " used" : ""
    return value(snapshot) + suffix
  }
}

struct MenuBarStatusTextInput {
  let snapshot: SystemSnapshot
  let showDisk: Bool
  let showCPU: Bool
  let showMemory: Bool
  let memoryDisplay: MenuBarMemoryDisplay
}

enum MenuBarStatusText {
  static func make(_ input: MenuBarStatusTextInput) -> String {
    var segments: [String] = []

    if input.showDisk {
      segments.append("\(ByteText.compact(input.snapshot.diskAvailable)) disk free")
    }

    if input.showCPU {
      segments.append("CPU \(percentage(input.snapshot.cpuUsage))")
    }

    if input.showMemory {
      segments.append("RAM \(input.memoryDisplay.menuValue(input.snapshot))")
    }

    return segments.joined(separator: "  ")
  }

  static func percentage(_ ratio: Double?) -> String {
    guard let ratio else {
      return "--"
    }

    return "\((ratio * 100).formatted(.number.precision(.fractionLength(0))))%"
  }
}

struct MenuBarHealthLabel: View {
  @Environment(\.openWindow) private var openWindow
  @EnvironmentObject private var navigation: CleanNavigation
  let snapshot: SystemSnapshot
  let risk: MemoryRisk
  @ObservedObject var updates: AppUpdateController

  @AppStorage(MenuBarPreferenceKey.showHealth) private var showHealth = true
  @AppStorage(MenuBarPreferenceKey.showCPU) private var showCPU = true
  @AppStorage(MenuBarPreferenceKey.showMemory) private var showMemory = true
  @AppStorage(MenuBarPreferenceKey.showDisk) private var showDisk = true
  @AppStorage(MenuBarPreferenceKey.memoryDisplay) private var memoryDisplay = MenuBarMemoryDisplay
    .available

  var body: some View {
    Image(
      nsImage: MenuBarLabelRenderer.cached(
        .init(
          key:
            "\(accessibilityLabel)|\(risk)|\(showHealth)|\(besideRelease)|\(updates.version ?? "")|\(NSApp?.effectiveAppearance.name.rawValue ?? "")",
          content: { metrics }, colored: true))
    )
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(accessibilityLabel)
    .help(accessibilityLabel)
    .task {
      if let window = AppLaunch.initialWindow.consume() {
        if let page = CleanPage.destination(for: window) { navigation.page = page }
        openWindow.dashboard()
      }
    }
    .onReceive(NotificationCenter.default.publisher(for: .openMemoryRescue)) { _ in
      navigation.page = .memory
      openWindow.dashboard()
    }
    .onReceive(NotificationCenter.default.publisher(for: .openProjects)) { _ in
      navigation.page = .projects
      openWindow.dashboard()
    }
    .onReceive(NotificationCenter.default.publisher(for: .openWorkspace)) { _ in
      openWindow.dashboard()
    }
    .onReceive(NotificationCenter.default.publisher(for: .openAppRecovery)) { _ in
      navigation.page = .recovery
      openWindow.dashboard()
    }
    .onReceive(NotificationCenter.default.publisher(for: .openStorageReview)) { _ in
      navigation.storagePage = .clean
      navigation.page = .storage
      openWindow.dashboard()
    }
  }

  /// The dev build shrinks to its mark and a DEV tag while the released app runs, so the two never
  /// put the same readings side by side in the menu bar.
  private var besideRelease: Bool {
    AppBrand.isDevelopmentBuild
      && !NSRunningApplication.runningApplications(withBundleIdentifier: AppBrand.bundleIdentifier)
        .isEmpty
  }

  var metrics: some View {
    let besideRelease = besideRelease
    return MenuBarMetrics(
      snapshot: snapshot, risk: risk, updateVersion: updates.version, showHealth: showHealth,
      showCPU: showCPU && !besideRelease, showMemory: showMemory && !besideRelease,
      showDisk: showDisk && !besideRelease, memoryDisplay: memoryDisplay)
  }

  private var accessibilityLabel: String {
    let metrics = MenuBarStatusText.make(
      .init(
        snapshot: snapshot, showDisk: showDisk, showCPU: showCPU, showMemory: showMemory,
        memoryDisplay: memoryDisplay))
    let update = updates.version.map { " Update \($0) is ready." } ?? ""
    return "\(AppBrand.name), Mac \(snapshot.healthStatus.title). \(metrics).\(update)"
  }
}

struct MenuBarMetrics: View {
  let snapshot: SystemSnapshot
  let risk: MemoryRisk
  /// A newer BlitzClean found by the updater, shown as a mint dot on the icon.
  let updateVersion: String?
  let showHealth: Bool
  let showCPU: Bool
  let showMemory: Bool
  let showDisk: Bool
  let memoryDisplay: MenuBarMemoryDisplay

  var body: some View {
    HStack(spacing: 8) {
      MenuBarAppIcon(badge: badge)
      if AppBrand.isDevelopmentBuild {
        Text("DEV").font(.system(size: 9, weight: .bold)).tracking(0.4)
          .padding(.horizontal, 4).padding(.vertical, 1)
          .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(.primary, lineWidth: 1))
      }
      if showCPU {
        MenuBarMetric(
          title: "CPU", value: snapshot.cpuUsage.map(PercentText.make) ?? "—",
          tone: snapshot.cpuUsage.map(MenuBarTones.cpu) ?? .muted, colored: showHealth)
      }
      if showMemory {
        MenuBarMetric(
          title: "RAM",
          value: memoryDisplay.menuValue(snapshot),
          tone: risk > .normal ? risk.tone : snapshot.memoryPressure.tone, colored: showHealth)
      }
      if showDisk {
        MenuBarMetric(
          title: "FREE",
          value: snapshot.diskTotal > 0 ? ByteText.compact(snapshot.diskAvailable) : "—",
          tone: MenuBarTones.disk(snapshot), colored: showHealth)
      }
    }.frame(height: 22)
  }

  /// Attention outranks an update: amber or red while memory is at risk, mint while an update waits.
  private var badge: Color? {
    if risk > .normal { return showHealth ? risk.tone.color : BlitzUI.warning }
    return updateVersion == nil ? nil : BlitzUI.mint
  }
}

/// The app's own icon, as BlitzRecorder shows it, with an optional status dot in its corner.
struct MenuBarAppIcon: View {
  let badge: Color?

  var body: some View {
    Group {
      if let icon = AppBrand.icon {
        Image(nsImage: icon).resizable().interpolation(.high)
      } else {
        Image(systemName: "bolt.fill").font(.system(size: 12, weight: .semibold))
      }
    }.frame(width: 18, height: 18)
      .overlay(alignment: .topTrailing) {
        if let badge {
          Circle().fill(badge).frame(width: 7, height: 7)
            .overlay(Circle().strokeBorder(Color.black.opacity(0.55), lineWidth: 1))
            .offset(x: 2, y: -1)
        }
      }
  }
}

enum MenuBarTones {
  static func cpu(_ usage: Double) -> BlitzStatusTone {
    if usage >= 0.95 {
      return .critical
    }

    if usage >= 0.75 {
      return .warning
    }

    return .good
  }

  static func disk(_ snapshot: SystemSnapshot) -> BlitzStatusTone {
    BlitzStatusTone.forDisk(
      DiskCapacityInput(available: snapshot.diskAvailable, total: snapshot.diskTotal))
  }
}

private struct MenuBarMetric: View {
  let title: String
  let value: String
  let tone: BlitzStatusTone
  let colored: Bool

  var body: some View {
    HStack(spacing: 4) {
      Image(systemName: title == "CPU" ? "cpu" : title == "RAM" ? "memorychip" : "internaldrive")
        .font(.system(size: 12, weight: .medium))
      Text(value).font(.system(size: 12, weight: .semibold)).monospacedDigit()
        .foregroundStyle(colored && (tone == .warning || tone == .critical) ? tone.color : .primary)
    }.fixedSize()
  }
}

@MainActor
enum MenuBarLabelRenderer {
  struct CachedRequest<Content: View> {
    /// Everything the image shows; the same key reuses the last image.
    let key: String
    let content: () -> Content
    let colored: Bool
  }

  @MainActor private static var last: (key: String, image: NSImage)?

  /// The label redraws whenever any reading changes, though most changes round to the same text.
  @MainActor static func cached<Content: View>(_ request: CachedRequest<Content>) -> NSImage {
    if let last, last.key == request.key { return last.image }
    let image = image(content: request.content(), colored: request.colored)
    last = (request.key, image)
    return image
  }

  static func image(content: some View, colored: Bool) -> NSImage {
    let isDark = NSApp?.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    let renderer = ImageRenderer(
      content:
        content
        .foregroundStyle(colored ? (isDark ? Color.white : Color.black) : Color.black)
        .environment(\.colorScheme, isDark ? .dark : .light)
        .padding(.horizontal, 1)
    )
    renderer.scale = 2

    guard let cgImage = renderer.cgImage else {
      return NSImage()
    }

    let image = NSImage(
      cgImage: cgImage,
      size: NSSize(width: CGFloat(cgImage.width) / 2, height: CGFloat(cgImage.height) / 2))
    image.isTemplate = !colored
    return image
  }
}

struct MenuBarDisplayControls: View {
  @AppStorage(MenuBarPreferenceKey.showHealth) private var showHealth = true
  @AppStorage(MenuBarPreferenceKey.showCPU) private var showCPU = true
  @AppStorage(MenuBarPreferenceKey.showMemory) private var showMemory = true
  @AppStorage(MenuBarPreferenceKey.showDisk) private var showDisk = true
  @AppStorage(MenuBarPreferenceKey.memoryDisplay) private var memoryDisplay = MenuBarMemoryDisplay
    .available

  var body: some View {
    let shown = [showCPU, showMemory, showDisk].filter { $0 }.count
    Group {
      Toggle("CPU", isOn: $showCPU).disabled(showCPU && shown == 1)
      Toggle("Memory", isOn: $showMemory).disabled(showMemory && shown == 1)
      if showMemory {
        BlitzSegmentedPicker(
          title: "Memory value", options: MenuBarMemoryDisplay.allCases,
          selection: $memoryDisplay, label: { $0.label }
        )
        .frame(maxWidth: 360)
        .help("Available memory includes memory macOS can reclaim for apps.")
      }
      Toggle("Disk free", isOn: $showDisk).disabled(showDisk && shown == 1)
      Toggle("Status colors", isOn: $showHealth).disabled(shown == 0)
    }.toggleStyle(BlitzSwitchStyle())
      .help(shown == 1 ? "Keep at least one value in the menu bar." : "")
  }
}
