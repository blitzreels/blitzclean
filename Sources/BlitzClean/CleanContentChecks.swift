import Darwin
import Foundation

final class CleanContentChecks: @unchecked Sendable {
  struct DuplicateRequest {
    let top: [String]
    let nested: [String]
  }

  private struct Key: Hashable {
    let identity: FileIdentity
    let logicalBytes: Int64
    let modified: Date
  }

  private static let budget: TimeInterval = 60
  private static let downloadMarks: [String] = [
    "com.apple.quarantine", "com.apple.metadata:kMDItemWhereFroms",
  ]
  private let lock = NSLock()
  private var digests: [Key: String] = [:]
  private var unpackedZips: [Key: [String]] = [:]

  static func isDownloaded(_ path: String) -> Bool {
    downloadMarks.contains { getxattr(path, $0, nil, 0, 0, XATTR_NOFOLLOW) > 0 }
  }

  func unpacked(_ path: String) -> [String]? {
    guard let key = key(path) else { return nil }
    if let known = lock.withLock({ unpackedZips[key] }),
      known.allSatisfy({ access($0, F_OK) == 0 })
    {
      return known
    }
    let contents = UnpackedArchive.contents(
      .init(path: path, deadline: .now.addingTimeInterval(Self.budget)))
    if let contents { lock.withLock { unpackedZips[key] = contents } }
    return contents
  }

  func duplicates(_ request: DuplicateRequest) -> [String: String] {
    let deadline = Date.now.addingTimeInterval(Self.budget)
    let top = Set(request.top)
    var bySize: [Int64: [ReviewFile]] = [:]
    for path in top.union(request.nested) {
      var info = stat()
      guard lstat(path, &info) == 0, !info.isInCloudOnly, let file = ReviewFile.read(path),
        file.path == path, file.logicalBytes >= Int64(CleanScanner.smallest)
      else { continue }
      bySize[file.logicalBytes, default: []].append(file)
    }
    var originals: [String: String] = [:]
    for bucket in bySize.values where bucket.contains(where: { top.contains($0.path) }) {
      guard bucket.count > 1, !Task.isCancelled else { continue }
      var byDigest: [String: [ReviewFile]] = [:]
      for file in bucket {
        guard let digest = digest(.init(file: file, deadline: deadline)) else { continue }
        byDigest[digest, default: []].append(file)
      }
      for copies in byDigest.values where copies.count > 1 {
        guard let original = Self.original(.init(copies: copies, top: top)) else { continue }
        for copy in copies where copy.path != original.path && top.contains(copy.path) {
          guard copy.fileIdentity != original.fileIdentity else { continue }
          originals[copy.path] = original.path
        }
      }
    }
    return originals
  }

  struct Copies {
    let copies: [ReviewFile]
    let top: Set<String>
  }

  static func original(_ input: Copies) -> ReviewFile? {
    input.copies.min { left, right in
      let leftRank = (input.top.contains(left.path) ? 1 : 0, left.name.count, left.path)
      let rightRank = (input.top.contains(right.path) ? 1 : 0, right.name.count, right.path)
      return leftRank < rightRank
    }
  }

  private func digest(_ request: MediaDuplicateScanner.DigestRequest) -> String? {
    guard let key = key(request.file.path) else { return nil }
    if let known = lock.withLock({ digests[key] }) { return known }
    guard let value = try? MediaDuplicateScanner.digest(request) else { return nil }
    lock.withLock { digests[key] = value }
    return value
  }

  private func key(_ path: String) -> Key? {
    var info = stat()
    guard lstat(path, &info) == 0 else { return nil }
    return .init(
      identity: .init(device: info.st_dev, inode: info.st_ino), logicalBytes: info.st_size,
      modified: info.modified)
  }
}
