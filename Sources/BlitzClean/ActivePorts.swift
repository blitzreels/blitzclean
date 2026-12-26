import AppKit
import Foundation

struct PortListener: Hashable, Sendable {
  let processID: Int32
  let port: Int
  let isShared: Bool
}

enum PortListing {
  static func listeners(_ output: String) -> [PortListener]? {
    guard LsofFields.isWellFormed(output) else { return nil }
    var processID: Int32?
    var found: [PortListener] = []
    for line in output.split(whereSeparator: \.isNewline) {
      switch line.first {
      case "p": processID = Int32(line.dropFirst())
      case "n":
        let endpoint = line.dropFirst()
        guard let processID, let separator = endpoint.lastIndex(of: ":"),
          let port = Int(endpoint[endpoint.index(after: separator)...].prefix { $0.isNumber })
        else { continue }
        let host = endpoint[..<separator]
        let isLocal = host.hasPrefix("127.") || host == "[::1]" || host == "localhost"
        found.append(.init(processID: processID, port: port, isShared: !isLocal))
      default: continue
      }
    }
    return found
  }

  static func ports(_ listeners: [PortListener]) -> [Int32: [Int]] {
    Dictionary(grouping: listeners, by: \.processID).mapValues { Set($0.map(\.port)).sorted() }
  }
}

enum PortOwner: Equatable, Sendable {
  case process
  case helper(String)
  case service
  case app(String)
  case macOS

  var rank: Int {
    switch self {
    case .process: 0
    case .helper: 1
    case .service: 2
    case .app: 3
    case .macOS: 4
    }
  }

  var isOther: Bool { rank > 2 }

  var takesForceQuit: Bool {
    switch self {
    case .process, .helper, .service: true
    case .app, .macOS: false
    }
  }

  static func appName(_ path: String) -> String {
    (PathName.last(path) as NSString).deletingPathExtension
  }

  struct Request {
    let executable: String
    let parentExecutable: String?
    let parentProcessID: Int32
    let isManaged: Bool
    let apps: Set<String>
  }

  private static let systemPrefixes = ["/System/", "/usr/libexec/", "/usr/sbin/", "/sbin/"]

  static func of(_ request: Request) -> Self {
    let path = request.executable
    if systemPrefixes.contains(where: path.hasPrefix) { return .macOS }
    if let app = runningApp(.init(path: path, apps: request.apps)) { return .app(app) }
    if request.parentProcessID == 1 { return request.isManaged ? .service : .process }
    if let parent = request.parentExecutable,
      let app = runningApp(.init(path: parent, apps: request.apps))
    {
      return .helper(app)
    }
    return .process
  }

  private struct AppLookup {
    let path: String
    let apps: Set<String>
  }

  private static func runningApp(_ lookup: AppLookup) -> String? {
    guard !lookup.path.contains(".framework/Versions/"),
      let app = LeftoverProcessFinder.enclosingApp(lookup.path), lookup.apps.contains(app)
    else { return nil }
    return app
  }
}

struct PortHolder: Identifiable, Equatable, Sendable {
  let identity: DevProcessIdentity
  let name: String
  let owner: PortOwner
  let directory: String?
  let ports: [Int]
  let isShared: Bool
  let memoryBytes: UInt64?

  var processID: Int32 { identity.process.processID }
  var id: String {
    "\(processID)-\(identity.process.startSeconds)-\(identity.process.startMicroseconds)"
  }
  var startedAt: Date { identity.process.startedAt }
  var isAirPlay: Bool { owner == .macOS && name == "ControlCenter" && ports.contains(5000) }
  var title: String { isAirPlay ? "AirPlay Receiver" : name }

  func matches(_ query: String) -> Bool {
    query.isEmpty || title.localizedCaseInsensitiveContains(query)
      || ports.contains { String($0).contains(query) }
      || directory?.localizedCaseInsensitiveContains(query) == true
      || String(processID) == query
  }

  struct Input {
    let listeners: [PortListener]
    let records: [RawProcessRecord]
    let executables: [Int32: String]
    let directories: [Int32: String]
    let footprints: [Int32: UInt64]
    let identities: [Int32: DevProcessIdentity]
    let managedIDs: Set<Int32>
    let apps: Set<String>
  }

  static func all(_ input: Input) -> [PortHolder] {
    let records = Dictionary(
      input.records.map { ($0.processID, $0) }, uniquingKeysWith: { first, _ in first })
    let ports = PortListing.ports(input.listeners)
    let shared = Set(input.listeners.filter(\.isShared).map(\.processID))
    return ports.compactMap { processID, held -> PortHolder? in
      guard let record = records[processID], let identity = input.identities[processID],
        ports[record.parentProcessID] != held
      else { return nil }
      let executable = input.executables[processID] ?? identity.executable
      let owner = PortOwner.of(
        .init(
          executable: executable, parentExecutable: input.executables[record.parentProcessID],
          parentProcessID: record.parentProcessID,
          isManaged: input.managedIDs.contains(processID), apps: input.apps))
      let directory = input.directories[processID].flatMap { $0 == "/" ? nil : $0 }
      return PortHolder(
        identity: identity,
        name: name(.init(owner: owner, executable: executable, arguments: record.arguments)),
        owner: owner, directory: owner.isOther ? nil : directory, ports: held,
        isShared: shared.contains(processID), memoryBytes: input.footprints[processID])
    }.sorted { ($0.owner.rank, $0.ports[0]) < ($1.owner.rank, $1.ports[0]) }
  }

  private struct Naming {
    let owner: PortOwner
    let executable: String
    let arguments: String
  }

  private static func name(_ input: Naming) -> String {
    if case .app(let path) = input.owner {
      return PortOwner.appName(path)
    }
    let name = PathName.last(input.executable)
    let arguments = DevProcessClassifier.argumentTokens(input.arguments)
    let shown = PathName.last(arguments.first ?? name).lowercased()
    guard shown.hasPrefix(name.lowercased()) || name.lowercased().hasPrefix(shown) else {
      return input.arguments.trimmingCharacters(in: .whitespaces)
    }
    return LeftoverProcessFinder.title(.init(name: name, arguments: arguments))
  }
}

enum PortStopResult: Equatable, Sendable {
  case closed
  case stillOpen
  case reopened(by: String)
  case refused(String)
}

enum PortStopper {
  struct Request: Sendable {
    let holder: PortHolder
    let force: Bool
  }

  static func stop(_ request: Request) async -> PortStopResult {
    let holder = request.holder
    guard let current = DevProcessIdentity.read(holder.processID),
      holder.identity.matches(current)
    else { return .refused("already closed or changed. The list is refreshed.") }
    if WorkspacePreferences.isKeptRunning(holder.directory) {
      return .refused("is in a project set to Keep running, so it was left alone.")
    }
    if let reason = await ask(request) { return .refused(reason) }
    for _ in 0..<16 where isAlive(holder) {
      try? await Task.sleep(for: .milliseconds(250))
    }
    guard !isAlive(holder) else { return .stillOpen }
    try? await Task.sleep(for: .milliseconds(700))
    return newOwner(holder).map { .reopened(by: $0) } ?? .closed
  }

  private static func ask(_ request: Request) async -> String? {
    switch request.holder.owner {
    case .macOS: return "belongs to macOS and can't be stopped here."
    case .app(let path):
      return await quitApp(path) ? nil : "couldn't be asked to quit."
    case .service:
      return request.force ? signal(request) : stopService(request)
    case .process, .helper:
      return signal(request)
    }
  }

  private static func signal(_ request: Request) -> String? {
    let outcome = ProcessSignal.send(
      .init(expected: request.holder.identity, signal: request.force ? SIGKILL : SIGTERM))
    return outcome.wasSent ? nil : "changed or is protected, so it was left alone."
  }

  @MainActor private static func quitApp(_ path: String) -> Bool {
    let app = NSWorkspace.shared.runningApplications.first {
      $0.bundleURL?.standardizedFileURL.path == path
    }
    return app?.terminate() ?? false
  }

  private static func stopService(_ request: Request) -> String? {
    let listed = DeveloperCommand.run(
      .init(
        executable: "/bin/launchctl", arguments: ["list"], timeout: 3,
        maximumBytes: 1_024 * 1_024)
    ).read(LeftoverProcessFinder.launchdLabels)
    guard case .success(let labels) = listed else {
      return "couldn't be checked against the services macOS runs."
    }
    guard let label = labels[request.holder.processID] else { return signal(request) }
    guard !label.hasPrefix("com.apple.") else {
      return "belongs to macOS and can't be stopped here."
    }
    let result = DeveloperCommand.run(
      .init(
        executable: "/bin/launchctl", arguments: ["bootout", "gui/\(getuid())/\(label)"],
        timeout: 20, maximumBytes: 64 * 1_024))
    return [0, 36].contains(result.status) ? nil : "couldn't be stopped by macOS."
  }

  private static func isAlive(_ holder: PortHolder) -> Bool {
    DevProcessIdentity.read(holder.processID).map(holder.identity.matches) ?? false
  }

  private static func newOwner(_ holder: PortHolder) -> String? {
    guard
      case .success(let listeners) = DeveloperCommand.run(ProcessCommands.listeningPorts)
        .readMatches(PortListing.listeners),
      let taken = listeners.first(where: { holder.ports.contains($0.port) }),
      let identity = DevProcessIdentity.read(taken.processID)
    else { return nil }
    return PathName.last(identity.executable)
  }
}

@MainActor
final class ActivePortsModel: ObservableObject {
  @Published private(set) var stopping: Set<String> = []
  @Published private(set) var stubborn: Set<String> = []
  @Published private(set) var message: String?

  struct Stop {
    let holders: [PortHolder]
    let force: Bool
    let onFinished: () -> Void
  }

  func stop(_ request: Stop) {
    let holders = request.holders.filter { !stopping.contains($0.id) }
    guard !holders.isEmpty else { return }
    let ids = Set(holders.map(\.id))
    stopping.formUnion(ids)
    message = nil
    Task {
      let force = request.force
      let results = await withTaskGroup(of: (PortHolder, PortStopResult).self) { group in
        for holder in holders {
          group.addTask {
            (holder, await PortStopper.stop(.init(holder: holder, force: force)))
          }
        }
        var results: [(holder: PortHolder, result: PortStopResult)] = []
        for await result in group { results.append(result) }
        return results
      }
      stopping.subtract(ids)
      for entry in results {
        if entry.result == .stillOpen {
          stubborn.insert(entry.holder.id)
        } else {
          stubborn.remove(entry.holder.id)
        }
      }
      message = Self.message(results)
      request.onFinished()
    }
  }

  nonisolated static func message(_ results: [(holder: PortHolder, result: PortStopResult)])
    -> String
  {
    let closed = results.filter { $0.result == .closed }
    var parts: [String] = []
    if !closed.isEmpty {
      let ports = closed.flatMap(\.holder.ports).sorted().map(String.init)
      parts.append(
        "\(ports.count == 1 ? "Port" : "Ports") \(ports.formatted(.list(type: .and))) \(ports.count == 1 ? "is" : "are") free."
      )
    }
    for entry in results.sorted(by: { $0.holder.ports[0] < $1.holder.ports[0] }) {
      let name = entry.holder.title
      switch entry.result {
      case .closed: continue
      case .stillOpen:
        if case .app = entry.holder.owner {
          parts.append("\(name) is still open. It may be asking you something.")
        } else {
          parts.append("\(name) is still running. Force Quit ends it now.")
        }
      case .reopened(let owner):
        parts.append(
          "\(name) stopped, but \(owner) opened port \(entry.holder.ports[0]) again. Stop what restarts it."
        )
      case .refused(let reason): parts.append("\(name) \(reason)")
      }
    }
    return parts.joined(separator: " ")
  }
}
