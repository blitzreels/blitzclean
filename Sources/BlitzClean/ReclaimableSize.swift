import Darwin
import Foundation

enum ReclaimableSize {
  struct Request {
    let path: UnsafePointer<CChar>
    let metadata: stat
  }

  private static let privateSize = attrgroup_t(0x0000_0008)
  private static let options = UInt32(0x0000_0001 | 0x0000_0020)

  static func of(_ request: Request) -> UInt64 {
    let allocated = AllocatedSize.of(request.metadata)
    guard allocated > 0 else { return 0 }
    return min(allocated, unshared(request.path) ?? allocated)
  }

  private static func unshared(_ path: UnsafePointer<CChar>) -> UInt64? {
    var list = attrlist()
    list.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
    list.forkattr = privateSize
    return withUnsafeTemporaryAllocation(byteCount: 32, alignment: 8) { buffer in
      guard getattrlist(path, &list, buffer.baseAddress!, buffer.count, options) == 0,
        buffer.loadUnaligned(fromByteOffset: 0, as: UInt32.self) >= 12
      else { return nil }
      return UInt64(max(0, buffer.loadUnaligned(fromByteOffset: 4, as: Int64.self)))
    }
  }
}

struct ContentReading: Equatable, Sendable {
  struct Request {
    let path: String
    let collectFilesFrom: Int64
    let unusedSince: Date
  }

  let bytes: UInt64
  let newest: Date
  let entries: Int
  let holdsSocket: Bool
  let files: [String]

  static func read(_ request: Request) -> Self? {
    guard let tree = FileTree(.init(path: request.path, needsMetadata: true)) else { return nil }
    var bytes: UInt64 = 0
    var newest = Date.distantPast
    var entries = 0
    var holdsSocket = false
    var files: [String] = []
    var links: [FileIdentity: nlink_t] = [:]
    while let entry = tree.next() {
      if entries % 256 == 0, Task.isCancelled { return nil }
      if entry.kind == .directoryEnd { continue }
      guard entry.kind != .unreadable, entry.kind != .unreadableDirectory,
        let metadata = entry.metadata
      else { return nil }
      entries += 1
      newest = max(newest, metadata.modified)
      guard newest <= request.unusedSince else { return nil }
      let type = metadata.st_mode & S_IFMT
      if type == S_IFSOCK || type == S_IFIFO { holdsSocket = true }
      guard entry.kind == .file else { continue }
      if metadata.st_nlink > 1 {
        let identity = FileIdentity(device: metadata.st_dev, inode: metadata.st_ino)
        links[identity, default: 0] += 1
        guard links[identity] == metadata.st_nlink else { continue }
      }
      bytes += entry.reclaimable
      if metadata.st_size >= request.collectFilesFrom { files.append(entry.path) }
    }
    guard tree.completed, entries > 0 else { return nil }
    return .init(
      bytes: bytes, newest: newest, entries: entries, holdsSocket: holdsSocket, files: files)
  }
}

extension stat {
  var isInCloudOnly: Bool { st_flags & 0x4000_0000 != 0 }

  var modified: Date {
    Date(
      timeIntervalSince1970: Double(st_mtimespec.tv_sec) + Double(st_mtimespec.tv_nsec) / 1e9)
  }
}
