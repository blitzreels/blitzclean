import Darwin
import Foundation
import zlib

struct ZipDirectory {
  struct Entry: Equatable, Sendable {
    let name: String
    let bytes: UInt64
    let checksum: UInt32
  }

  private static let largestDirectory: UInt64 = 256 * 1_024 * 1_024

  static func entries(_ path: String) -> [Entry]? {
    guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
    defer { try? handle.close() }
    guard let length = try? handle.seekToEnd(), length >= 22 else { return nil }
    let tailStart = length - min(length, 65_557 + 20)
    guard let tail = read(.init(handle: handle, offset: tailStart, count: length - tailStart)),
      let end = endRecord(tail)
    else { return nil }
    var count = UInt64(tail.number(at: end + 10, as: UInt16.self))
    var size = UInt64(tail.number(at: end + 12, as: UInt32.self))
    var offset = UInt64(tail.number(at: end + 16, as: UInt32.self))
    if count == 0xFFFF || size == 0xFFFF_FFFF || offset == 0xFFFF_FFFF {
      guard end >= 20, tail.number(at: end - 20, as: UInt32.self) == 0x0706_4b50 else { return nil }
      let position = tail.number(at: end - 12, as: UInt64.self)
      guard position < length,
        let record = read(.init(handle: handle, offset: position, count: 56)),
        record.number(at: 0, as: UInt32.self) == 0x0606_4b50
      else { return nil }
      count = record.number(at: 32, as: UInt64.self)
      size = record.number(at: 40, as: UInt64.self)
      offset = record.number(at: 48, as: UInt64.self)
    }
    guard size <= largestDirectory, offset <= length, size <= length - offset,
      let directory = read(.init(handle: handle, offset: offset, count: size))
    else { return nil }
    let entries = parse(directory)
    return entries.map(\.count).map(UInt64.init) == count ? entries : nil
  }

  private struct ReadRequest {
    let handle: FileHandle
    let offset: UInt64
    let count: UInt64
  }

  private static func read(_ request: ReadRequest) -> [UInt8]? {
    guard (try? request.handle.seek(toOffset: request.offset)) != nil,
      let data = try? request.handle.read(upToCount: Int(request.count)),
      data.count == Int(request.count)
    else { return request.count == 0 ? [] : nil }
    return [UInt8](data)
  }

  private static func endRecord(_ tail: [UInt8]) -> Int? {
    guard tail.count >= 22 else { return nil }
    return stride(from: tail.count - 22, through: 0, by: -1).first {
      tail[$0] == 0x50 && tail.number(at: $0, as: UInt32.self) == 0x0605_4b50
        && $0 + 22 + Int(tail.number(at: $0 + 20, as: UInt16.self)) == tail.count
    }
  }

  private static func parse(_ bytes: [UInt8]) -> [Entry]? {
    var entries: [Entry] = []
    var cursor = 0
    while cursor < bytes.count {
      guard cursor + 46 <= bytes.count, bytes.number(at: cursor, as: UInt32.self) == 0x0201_4b50
      else { return nil }
      let nameLength = Int(bytes.number(at: cursor + 28, as: UInt16.self))
      let extraLength = Int(bytes.number(at: cursor + 30, as: UInt16.self))
      let commentLength = Int(bytes.number(at: cursor + 32, as: UInt16.self))
      let nameEnd = cursor + 46 + nameLength
      let extraEnd = nameEnd + extraLength
      guard extraEnd + commentLength <= bytes.count,
        let name = String(validatingUTF8Bytes: bytes[(cursor + 46)..<nameEnd]), !name.isEmpty
      else { return nil }
      var size = UInt64(bytes.number(at: cursor + 24, as: UInt32.self))
      if size == 0xFFFF_FFFF {
        guard let large = largeSize(bytes[nameEnd..<extraEnd]) else { return nil }
        size = large
      }
      entries.append(
        .init(
          name: name, bytes: size, checksum: bytes.number(at: cursor + 16, as: UInt32.self)))
      cursor = extraEnd + commentLength
    }
    return entries
  }

  private static func largeSize(_ slice: ArraySlice<UInt8>) -> UInt64? {
    let extra = [UInt8](slice)
    var cursor = 0
    while cursor + 4 <= extra.count {
      let length = Int(extra.number(at: cursor + 2, as: UInt16.self))
      guard cursor + 4 + length <= extra.count else { return nil }
      if extra.number(at: cursor, as: UInt16.self) == 1, length >= 8 {
        return extra.number(at: cursor + 4, as: UInt64.self)
      }
      cursor += 4 + length
    }
    return nil
  }
}

extension [UInt8] {
  fileprivate func number<Value: FixedWidthInteger>(at offset: Int, as type: Value.Type) -> Value {
    withUnsafeBytes {
      Value(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: Value.self))
    }
  }
}

extension String {
  fileprivate init?(validatingUTF8Bytes bytes: ArraySlice<UInt8>) {
    guard let text = String(bytes: bytes, encoding: .utf8) else { return nil }
    self = text
  }
}

struct UnpackedArchive: Sendable {
  struct Request {
    let path: String
    let deadline: Date
  }

  let files: [ReviewFile]
  let note: String

  static func find(_ request: Request) -> Self? {
    guard let listed = ZipDirectory.entries(request.path) else { return nil }
    let entries = listed.filter { !$0.name.hasSuffix("/") && !isMetadata($0.name) }
    let members = entries.compactMap(Member.init)
    guard !members.isEmpty, members.count == entries.count else { return nil }
    let parent = (request.path as NSString).deletingLastPathComponent
    let stem = (PathName.last(request.path) as NSString).deletingPathExtension
    for base in [parent, parent + "/" + stem] {
      let files = members.compactMap { file(.init(member: $0, base: base)) }
      guard files.count == members.count else { continue }
      guard
        zip(files, members).allSatisfy({ file, member in
          checksum(.init(path: file.path, deadline: request.deadline)) == member.checksum
            && file.isUnchanged
        })
      else { return nil }
      let tops = Set(members.map(\.top))
      if base == parent, tops.count > 1 {
        return .init(files: files, note: "Unpacked next to it")
      }
      let folder = base == parent ? members[0].top : stem
      return .init(files: files, note: "Unpacked in “\(folder)”")
    }
    return nil
  }

  private static func isMetadata(_ name: String) -> Bool {
    name.hasPrefix("__MACOSX/") || PathName.last(name) == ".DS_Store"
      || PathName.last(name).hasPrefix("._")
  }

  /// A zip entry with its path written the way it is on disk. Entries such as "./photo.jpg" name the same file as
  /// "photo.jpg"; entries that could point outside the folder make the whole zip unusable as proof.
  private struct Member {
    let path: String
    let top: String
    let bytes: UInt64
    let checksum: UInt32

    init?(_ entry: ZipDirectory.Entry) {
      let parts = entry.name.split(separator: "/").filter { $0 != "." }
      guard !entry.name.hasPrefix("/"), !entry.name.contains("\0"), !parts.contains(".."),
        let first = parts.first
      else { return nil }
      path = parts.joined(separator: "/")
      top = String(first)
      bytes = entry.bytes
      checksum = entry.checksum
    }
  }

  private struct Placement {
    let member: Member
    let base: String
  }

  private static func file(_ placement: Placement) -> ReviewFile? {
    let path = placement.base + "/" + placement.member.path
    guard let file = ReviewFile.read(path), file.path == path,
      UInt64(max(0, file.logicalBytes)) == placement.member.bytes
    else { return nil }
    return file
  }

  static func checksum(_ request: Request) -> UInt32? {
    let descriptor = open(request.path, O_RDONLY | O_NOFOLLOW)
    guard descriptor >= 0 else { return nil }
    defer { close(descriptor) }
    var buffer = [UInt8](repeating: 0, count: 4 * 1_024 * 1_024)
    var value = crc32(0, nil, 0)
    while true {
      guard !Task.isCancelled, Date.now < request.deadline else { return nil }
      let count = Darwin.read(descriptor, &buffer, buffer.count)
      guard count >= 0 else { return nil }
      if count == 0 { return UInt32(truncatingIfNeeded: value) }
      value = crc32(value, buffer, uInt(count))
    }
  }
}
