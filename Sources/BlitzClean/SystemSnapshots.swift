import Foundation

struct LocalSnapshot: Identifiable, Equatable, Sendable {
  enum Kind: String, Equatable, Sendable {
    case stagedOSUpdate
    case osUpdate
    case timeMachine
    case other
  }

  let name: String
  let kind: Kind

  var id: String { name }
}

struct LocalSnapshotSummary: Equatable, Sendable {
  let snapshots: [LocalSnapshot]

  var hasStagedOSUpdate: Bool {
    snapshots.contains { $0.kind == .stagedOSUpdate }
  }

  var osUpdateCount: Int {
    snapshots.count { $0.kind == .stagedOSUpdate || $0.kind == .osUpdate }
  }

  var timeMachineCount: Int {
    snapshots.count { $0.kind == .timeMachine }
  }

  var isNotable: Bool {
    hasStagedOSUpdate || timeMachineCount > 0
  }
}

enum SystemSnapshots {
  static func read() -> Result<LocalSnapshotSummary, CommandReadError> {
    DeveloperCommand.run(
      .init(
        executable: "/usr/bin/tmutil", arguments: ["listlocalsnapshots", "/"],
        timeout: 10, maximumBytes: 1_024 * 1_024)
    ).read(parse)
  }

  /// Asks macOS to thin local Time Machine snapshots without administrator privileges.
  static func thinTimeMachine(targetBytes: UInt64 = 20_000_000_000) -> Result<
    String, CommandReadError
  > {
    DeveloperCommand.run(
      .init(
        executable: "/usr/bin/tmutil",
        arguments: ["thinlocalsnapshots", "/", String(targetBytes), "4"],
        timeout: 60, maximumBytes: 1_024 * 1_024)
    ).read { output in output.trimmingCharacters(in: .whitespacesAndNewlines) }
  }

  static func parse(_ output: String) -> LocalSnapshotSummary? {
    var snapshots: [LocalSnapshot] = []
    var sawHeaderOrSnapshot = false
    for rawLine in output.split(whereSeparator: \.isNewline) {
      let line = rawLine.trimmingCharacters(in: .whitespaces)
      guard !line.isEmpty else { continue }
      if line.hasPrefix("Snapshots for disk") || line.hasPrefix("Snapshots for volume") {
        sawHeaderOrSnapshot = true
        continue
      }
      if line.hasPrefix("com.apple.os.update-"), line.contains("MSUPrepareUpdate") {
        sawHeaderOrSnapshot = true
        snapshots.append(.init(name: line, kind: .stagedOSUpdate))
      } else if line.hasPrefix("com.apple.os.update-") {
        sawHeaderOrSnapshot = true
        snapshots.append(.init(name: line, kind: .osUpdate))
      } else if line.hasPrefix("com.apple.TimeMachine.") {
        sawHeaderOrSnapshot = true
        snapshots.append(.init(name: line, kind: .timeMachine))
      } else if line.hasPrefix("com.apple."), !line.contains(" ") {
        sawHeaderOrSnapshot = true
        snapshots.append(.init(name: line, kind: .other))
      }
    }
    if output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || sawHeaderOrSnapshot {
      return LocalSnapshotSummary(snapshots: snapshots)
    }
    return nil
  }
}
