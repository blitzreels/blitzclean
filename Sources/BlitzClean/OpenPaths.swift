import Darwin
import Foundation

struct OpenPaths: Sendable {
  struct Input {
    let files: String
    let commands: String
    let ownProcess: Int32
  }

  private let paths: [String]
  private let holders: [String: String]
  private let commands: [UInt8]

  static let none = OpenPaths(.init(files: "", commands: "", ownProcess: 0))

  init(_ input: Input) {
    var holders: [String: String] = [:]
    var skipping = false
    var process = ""
    for line in input.files.split(separator: "\n") {
      if line.first == "p" { skipping = Int32(line.dropFirst()) == input.ownProcess }
      if line.first == "c" { process = String(line.dropFirst()) }
      guard !skipping, line.hasPrefix("n/") else { continue }
      holders[String(line.dropFirst())] = process
    }
    self.holders = holders
    paths = holders.keys.sorted()
    commands = Array(input.commands.utf8)
  }

  static func read() -> Result<OpenPaths, CommandReadError> {
    let files = DeveloperCommand.run(
      .init(
        executable: "/usr/sbin/lsof", arguments: ["-nP", "-Fpcn", "-u", String(getuid())],
        timeout: 20, maximumBytes: 96 * 1_024 * 1_024)
    ).read { output -> String? in
      output.isEmpty || !LsofFields.isWellFormed(output) ? nil : output
    }
    let commands = DeveloperCommand.run(
      .init(
        executable: "/bin/ps", arguments: ["-axww", "-o", "args="], timeout: 10,
        maximumBytes: 32 * 1_024 * 1_024)
    ).read { output -> String? in output.isEmpty ? nil : output }
    switch (files, commands) {
    case (.success(let files), .success(let commands)):
      return .success(.init(.init(files: files, commands: commands, ownProcess: getpid())))
    case (.failure(let error), _), (_, .failure(let error)): return .failure(error)
    }
  }

  func use(_ path: String) -> String? {
    holder(path).map { $0.isEmpty ? "In use right now" : "In use by \($0)" }
  }

  /// The app or tool that has the file, or anything inside the folder, open or named in its command.
  private func holder(_ path: String) -> String? {
    let prefix = path + "/"
    let index = firstIndex(atLeast: path)
    if index < paths.count, paths[index] == path { return holders[path] }
    let inside = firstIndex(atLeast: prefix)
    if inside < paths.count, paths[inside].hasPrefix(prefix) { return holders[paths[inside]] }
    if let command = commandNaming(path) { return command }
    return path.hasPrefix("/private/tmp/") ? commandNaming(String(path.dropFirst(8))) : nil
  }

  private func commandNaming(_ path: String) -> String? {
    let needle = Array(path.utf8)
    guard !needle.isEmpty else { return nil }
    return commands.withUnsafeBytes { buffer -> String? in
      guard let base = buffer.baseAddress else { return nil }
      var start = 0
      while start < buffer.count,
        let match = memmem(base + start, buffer.count - start, needle, needle.count)
      {
        let found = base.distance(to: UnsafeRawPointer(match))
        let end = found + needle.count
        if end == buffer.count || Self.endsName(buffer[end]) {
          let line = (buffer[..<found].lastIndex(of: UInt8(ascii: "\n")) ?? -1) + 1
          let program = buffer[line...].prefix {
            $0 != UInt8(ascii: " ") && $0 != UInt8(ascii: "\n")
          }
          return PathName.last(String(decoding: program, as: UTF8.self))
        }
        start = found + 1
      }
      return nil
    }
  }

  private static func endsName(_ byte: UInt8) -> Bool {
    let character = Character(UnicodeScalar(byte))
    return byte < 128 && !character.isLetter && !character.isNumber && !"._-".contains(character)
  }

  private func firstIndex(atLeast value: String) -> Int {
    var low = 0
    var high = paths.count
    while low < high {
      let middle = (low + high) / 2
      if paths[middle] < value { low = middle + 1 } else { high = middle }
    }
    return low
  }
}

struct MountedImages: Sendable {
  let volumes: [String: String]

  static func read() -> Self {
    let result = DeveloperCommand.run(
      .init(
        executable: "/usr/bin/hdiutil", arguments: ["info", "-plist"], timeout: 15,
        maximumBytes: 8 * 1_024 * 1_024))
    return .init(volumes: result.status == 0 ? parse(Data(result.output.utf8)) : [:])
  }

  static func parse(_ data: Data) -> [String: String] {
    guard
      let plist = try? PropertyListSerialization.propertyList(from: data, format: nil)
        as? [String: Any], let images = plist["images"] as? [[String: Any]]
    else { return [:] }
    var volumes: [String: String] = [:]
    for image in images {
      guard let path = image["image-path"] as? String else { continue }
      let entities = image["system-entities"] as? [[String: Any]] ?? []
      let mount = entities.compactMap { $0["mount-point"] as? String }.first
      volumes[path] = mount.map(PathName.last) ?? PathName.last(path)
    }
    return volumes
  }
}
