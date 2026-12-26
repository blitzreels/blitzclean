import AppKit
import SwiftUI

struct PortStopReview {
  let holders: [PortHolder]
  let force: Bool

  private var single: PortHolder? { holders.count == 1 ? holders.first : nil }

  var needsConfirmation: Bool {
    guard !force, let single else { return true }
    return single.owner != .process
  }

  var title: String {
    guard let single else { return "Stop \(holders.count) servers?" }
    if force { return "Force quit \(single.title)?" }
    if case .app = single.owner { return "Quit \(single.title)?" }
    return "Stop \(single.title)?"
  }

  var message: String {
    guard let single else {
      return holders.map { holder in
        "\(holder.title) (\(holder.ports.map(String.init).joined(separator: ", "))) · \(holder.memoryBytes.map(ByteText.full) ?? "—")"
      }.joined(separator: "\n")
        + "\n\nEach one is asked to stop and frees its ports. Everything else in the list stays."
    }
    let ports = PortStopReview.ports(single.ports)
    if force { return "It ends immediately and cannot save its work. Frees \(ports)." }
    switch single.owner {
    case .app: return "Closing \(ports) closes the whole app. It can still ask you to save."
    case .service:
      return
        "This background service frees \(ports) and stays off until you log in again or start it yourself."
    case .helper(let path):
      return
        "\(PortOwner.appName(path)) started it and may stop working properly until you reopen it. Frees \(ports)."
    case .process, .macOS: return "Frees \(ports)."
    }
  }

  var confirmTitle: String {
    if force { return "Force Quit" }
    guard let single else { return "Stop all" }
    if case .app = single.owner { return "Quit" }
    return "Stop"
  }

  static func ports(_ ports: [Int]) -> String {
    (ports.count == 1 ? "port " : "ports ")
      + ports.map(String.init).formatted(.list(type: .and))
  }
}

struct ActivePortsSection: View {
  let holders: [PortHolder]
  @ObservedObject var model: ActivePortsModel
  let showsEverything: Bool
  let keptRoots: [String]
  let onStop: (PortStopReview) -> Void
  @State private var showsAll = false

  var body: some View {
    let own = holders.filter { !$0.owner.isOther }
    let visible = showsAll || showsEverything || own.isEmpty ? holders : own
    let servers = own.filter { $0.owner == .process && !isKept($0) }
    VStack(alignment: .leading, spacing: 10) {
      BlitzSectionHeader(title: "Active ports", count: holders.flatMap(\.ports).count) {
        if servers.count > 1 {
          Button("Stop \(servers.count)…") { onStop(.init(holders: servers, force: false)) }
            .blitzButton(.secondary).controlSize(.small).disabled(!model.stopping.isEmpty)
            .help("Stop the servers you started. Apps, their helpers and services stay.")
        }
      }
      if let message = model.message { BlitzStatusLine(text: message, tone: .working) }
      if !visible.isEmpty {
        VStack(spacing: 0) {
          ForEach(visible) { holder in
            ActivePortRow(
              holder: holder, isKept: isKept(holder),
              isBusy: model.stopping.contains(holder.id),
              isStubborn: model.stubborn.contains(holder.id),
              onStop: { onStop(.init(holders: [holder], force: $0)) })
            if holder.id != visible.last?.id { BlitzRowDivider(leading: 0) }
          }
        }.blitzTable()
      }
      if !own.isEmpty, own.count < holders.count, !showsEverything {
        Button(
          showsAll ? "Hide apps and macOS" : "Show \(holders.count - own.count) from apps and macOS"
        ) {
          showsAll.toggle()
        }.blitzButton(.quiet).controlSize(.small)
      }
    }
  }

  private func isKept(_ holder: PortHolder) -> Bool {
    guard let directory = holder.directory else { return false }
    return keptRoots.contains {
      WorkspacePreferences.contains(.init(directory: directory, root: $0))
    }
  }
}

private struct ActivePortRow: View {
  let holder: PortHolder
  let isKept: Bool
  let isBusy: Bool
  let isStubborn: Bool
  let onStop: (Bool) -> Void

  var body: some View {
    HStack(spacing: 14) {
      VStack(alignment: .leading, spacing: 2) {
        ForEach(holder.ports.prefix(3), id: \.self) { port in
          Button {
            if let url = URL(string: "http://localhost:\(port)") { NSWorkspace.shared.open(url) }
          } label: {
            Text(String(port)).font(BlitzType.rowTitle).monospacedDigit()
          }.buttonStyle(.plain).blitzPointingHand().help("Open http://localhost:\(String(port))")
        }
        if holder.ports.count > 3 {
          Text("+\(holder.ports.count - 3)").font(BlitzType.caption)
            .foregroundStyle(BlitzUI.tertiaryText)
        }
      }.frame(width: 56, alignment: .leading)
      icon
      VStack(alignment: .leading, spacing: 2) {
        HStack(spacing: 6) {
          Text(holder.title).font(BlitzType.rowTitle).lineLimit(1)
          if holder.isShared, holder.owner != .macOS {
            BlitzStatusBadge(title: "Open to your network", tone: .warning)
              .help("Other devices on your Wi-Fi can reach this port.")
          }
          if isKept {
            Image(systemName: "lock").font(.system(size: 10))
              .foregroundStyle(BlitzUI.secondaryText).help("This project is kept running")
          }
        }
        Text(detail).font(BlitzType.caption).foregroundStyle(BlitzUI.secondaryText)
          .lineLimit(1).truncationMode(.middle)
      }.frame(maxWidth: .infinity, alignment: .leading)
      Text(holder.memoryBytes.map(ByteText.full) ?? "—").font(BlitzType.numeric)
        .foregroundStyle(BlitzUI.secondaryText)
      action.frame(width: 96, alignment: .trailing)
      BlitzActionMenu(label: "More actions for \(holder.title)") {
        ForEach(holder.ports, id: \.self) { port in
          Button("Copy localhost:\(String(port))") {
            Pasteboard.copy("http://localhost:\(port)")
          }
        }
        if let directory = holder.directory {
          Button("Show folder in Finder") { Finder.reveal(directory) }
        }
        Button("Copy process ID") { Pasteboard.copy(String(holder.processID)) }
        if holder.owner.takesForceQuit {
          Divider()
          Button("Force Quit…", role: .destructive) { onStop(true) }.disabled(isKept)
        }
      }.disabled(isBusy)
    }.blitzRow()
  }

  @ViewBuilder private var icon: some View {
    if case .app(let path) = holder.owner {
      ApplicationIcon(source: .file(path), size: 28, fallback: "app")
    } else {
      ProjectIcon(
        directory: holder.directory, processName: holder.name, size: 28,
        fallbackSymbol: holder.owner == .macOS ? "apple.logo" : "network")
    }
  }

  @ViewBuilder private var action: some View {
    if holder.isAirPlay {
      Button("Settings") {
        if let url = URL(
          string: "x-apple.systempreferences:com.apple.AirDrop-Handoff-Settings.extension")
        {
          NSWorkspace.shared.open(url)
        }
      }.blitzButton(.secondary).controlSize(.small)
        .help("Turn off AirPlay Receiver to free ports 5000 and 7000.")
    } else if holder.owner == .macOS {
      Text("macOS").font(BlitzType.caption).foregroundStyle(BlitzUI.tertiaryText)
    } else {
      BlitzProcessButton(title: title, label: "\(title) \(holder.title)", isBusy: isBusy) {
        onStop(isStubborn && holder.owner.takesForceQuit)
      }.disabled(isKept)
        .help(
          isKept
            ? "Keep running is on for this project." : "Free \(PortStopReview.ports(holder.ports))."
        )
    }
  }

  private var title: String {
    if !holder.owner.takesForceQuit { return "Quit" }
    return isStubborn ? "Force Quit" : "Stop"
  }

  private var detail: String {
    let place: String? =
      switch holder.owner {
      case .process: holder.directory.map { ($0 as NSString).abbreviatingWithTildeInPath }
      case .helper(let path): "Started by \(PortOwner.appName(path))"
      case .service: "Background service"
      case .app: "App"
      case .macOS: holder.isAirPlay ? "macOS · turn it off in Settings" : "macOS"
      }
    return [
      place, "PID \(holder.processID)",
      "up \(MemoryControlView.uptime(since: holder.startedAt))",
    ].compactMap { $0 }.joined(separator: " · ")
  }
}
