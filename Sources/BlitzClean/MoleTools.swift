import AppKit
import SwiftUI

enum MoleTool: String, CaseIterable, Identifiable {
  case slim, uninstall, purge, clean, optimize

  var id: String { rawValue }

  var title: String {
    switch self {
    case .slim: "Slim apps"
    case .uninstall: "Remove apps"
    case .purge: "Old project files"
    case .clean: "Deep clean"
    case .optimize: "Refresh macOS"
    }
  }

  var detail: String {
    switch self {
    case .slim: "Removes the Intel code Apple silicon Macs never run"
    case .uninstall: "Deletes an app with everything it left behind"
    case .purge: "node_modules, dist, target and caches of old projects"
    case .clean: "System and app caches, including those that need your password"
    case .optimize: "Rebuilds system caches and repairs broken settings"
    }
  }

  var symbol: String {
    switch self {
    case .slim: "cpu"
    case .uninstall: "xmark.app"
    case .purge: "shippingbox"
    case .clean: "sparkles"
    case .optimize: "wrench.and.screwdriver"
    }
  }

  var startsAtOnce: Bool { self == .clean || self == .optimize }
}

struct MoleInstall: Equatable, Sendable {
  let path: String
  let version: String

  static func find() -> Self? {
    let paths = ["/opt/homebrew/bin/mo", "/usr/local/bin/mo"]
    guard let path = paths.first(where: FileManager.default.isExecutableFile) else { return nil }
    let output = DeveloperCommand.run(
      .init(executable: path, arguments: ["--version"], timeout: 10, maximumBytes: 65_536))
    guard case .success(let version) = output.read(version) else { return nil }
    return .init(path: path, version: version)
  }

  static func version(_ output: String) -> String? {
    let line = output.split(whereSeparator: \.isNewline).first { $0.hasPrefix("Mole version ") }
    return line.map { String($0.dropFirst("Mole version ".count)) }
  }

  func script(_ arguments: [String]) -> String {
    let command = ([path] + arguments).map(Self.quoted).joined(separator: " ")
    return "#!/bin/zsh\nrm -- \"$0\"\nclear\n\(command)\n"
  }

  private static func quoted(_ value: String) -> String {
    "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
  }

  @MainActor func open(_ arguments: [String]) throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
      "blitzclean-mole", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = folder.appendingPathComponent("Mole \(UUID().uuidString.prefix(8)).command")
    try Data(script(arguments).utf8).write(to: file)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
    guard NSWorkspace.shared.open(file) else { throw CocoaError(.executableLoad) }
  }
}

struct MoleCard: View {
  let install: MoleInstall
  let onRun: (MoleTool) -> Void
  let onProblem: (String) -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      BlitzSectionHeader(title: "Mole tools", count: nil) {
        HStack(spacing: 10) {
          Text("Version \(install.version)").font(BlitzType.caption)
            .foregroundStyle(BlitzUI.tertiaryText)
          Button("Update") { open(["update"]) }.blitzButton(.secondary).controlSize(.small)
            .help("Get the latest Mole in Terminal")
        }
      }
      VStack(spacing: 0) {
        ForEach(MoleTool.allCases) { tool in
          row(tool)
          if tool != MoleTool.allCases.last { BlitzRowDivider(leading: 0) }
        }
      }.blitzTable()
      Text("Opens in Terminal. Preview changes nothing.").font(BlitzType.caption)
        .foregroundStyle(BlitzUI.tertiaryText)
    }
  }

  private func row(_ tool: MoleTool) -> some View {
    HStack(spacing: 12) {
      Image(systemName: tool.symbol).frame(width: 24).foregroundStyle(BlitzUI.secondaryText)
      VStack(alignment: .leading, spacing: 2) {
        Text(tool.title).font(BlitzType.rowTitle)
        Text(tool.detail).font(BlitzType.caption).foregroundStyle(BlitzUI.secondaryText)
          .lineLimit(1)
      }
      Spacer(minLength: 12)
      Button("Preview") { open([tool.rawValue, "--dry-run"]) }.blitzButton(.quiet)
        .controlSize(.small).accessibilityLabel("Preview \(tool.title)")
      Button(tool.startsAtOnce ? "Run…" : "Choose") {
        if tool.startsAtOnce { onRun(tool) } else { open([tool.rawValue]) }
      }.blitzButton(.secondary).controlSize(.small).accessibilityLabel("Open \(tool.title)")
    }.blitzRow()
  }

  private func open(_ arguments: [String]) {
    do { try install.open(arguments) } catch {
      onProblem("Couldn't open Terminal: \(error.localizedDescription)")
    }
  }
}
