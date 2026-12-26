import Darwin
import Foundation

struct CleanProgress: Equatable, Sendable {
  let current: String
  let done: Int
  let total: Int
  let deletedBytes: UInt64
  let totalBytes: UInt64
}

struct CleanOutcome: Sendable {
  struct Kept: Identifiable, Equatable, Sendable {
    let item: CleanItem
    let reason: String
    var id: String { item.path }
  }

  let removed: [CleanItem]
  let kept: [Kept]
  let trashed: [TrashedItem]
  let method: RemovalGate.Method

  var removedBytes: UInt64 { removed.reduce(0) { $0 + $1.bytes } }
}

struct CleanRemover: Sendable {
  struct Request: Sendable {
    let items: [CleanItem]
    let method: RemovalGate.Method
    let progress: @Sendable (CleanProgress) -> Void
  }

  private struct Refusal: Error { let reason: String }

  private static let openCheckLifetime: TimeInterval = 3
  let openPaths: @Sendable () -> Result<OpenPaths, CommandReadError>
  let projectReady: @Sendable (StorageItem) -> StorageCleanupAvailability

  static let system = Self(openPaths: OpenPaths.read, projectReady: CleanupActivity.revalidate)

  func run(_ request: Request) -> CleanOutcome {
    let ordered = request.items.sorted {
      $0.backing.files.isEmpty != $1.backing.files.isEmpty
        ? !$0.backing.files.isEmpty : $0.bytes > $1.bytes
    }
    let totalBytes = ordered.reduce(0) { $0 + $1.bytes }
    var removed: [CleanItem] = []
    var kept: [CleanOutcome.Kept] = []
    var trashed: [TrashedItem] = []
    var deletedBytes: UInt64 = 0
    var open = OpenPaths.none
    var checkedAt = Date.distantPast
    for (index, item) in ordered.enumerated() {
      request.progress(
        .init(
          current: item.name, done: index, total: ordered.count, deletedBytes: deletedBytes,
          totalBytes: totalBytes))
      guard !Task.isCancelled else {
        kept.append(.init(item: item, reason: "Stopped before this one"))
        continue
      }
      do {
        try checkUnchanged(item)
        if let other = ordered.first(where: item.dependsOn) {
          throw Refusal(reason: "Kept because \(other.name) was selected too")
        }
        if Date.now.timeIntervalSince(checkedAt) > Self.openCheckLifetime {
          switch openPaths() {
          case .success(let paths): open = paths
          case .failure(let error):
            throw Refusal(reason: "Couldn't check open files: \(error.reason)")
          }
          checkedAt = .now
        }
        if let use = open.use(item.path) { throw Refusal(reason: use) }
        if case .project(let project) = item.removal,
          case .blocked(let reason) = projectReady(project)
        {
          throw Refusal(reason: reason)
        }
        let destination = try remove(
          .init(item: item, method: item.category == .trash ? .permanent : request.method))
        if let destination { trashed.append(.init(original: item.path, trashed: destination)) }
        removed.append(item)
        deletedBytes += item.bytes
      } catch let refusal as Refusal {
        kept.append(.init(item: item, reason: refusal.reason))
      } catch {
        kept.append(.init(item: item, reason: error.localizedDescription))
      }
    }
    return .init(removed: removed, kept: kept, trashed: trashed, method: request.method)
  }

  private func checkUnchanged(_ item: CleanItem) throws {
    var info = stat()
    guard lstat(item.path, &info) == 0 else { throw Refusal(reason: "Already gone") }
    guard FileIdentity(device: info.st_dev, inode: info.st_ino) == item.stamp.identity else {
      throw Refusal(reason: "Replaced since the scan")
    }
    if item.isFolder {
      guard
        ContentReading.read(
          .init(path: item.path, collectFilesFrom: .max, unusedSince: item.stamp.newest)) != nil
      else { throw Refusal(reason: "Used since the scan") }
    } else {
      guard info.st_size == item.stamp.logicalBytes, info.modified == item.stamp.newest else {
        throw Refusal(reason: "Changed since the scan")
      }
    }
    guard item.backing.files.allSatisfy({ access($0, F_OK) == 0 }) else {
      throw Refusal(reason: "Its other copy is gone, so this one stays")
    }
  }

  private struct Removal {
    let item: CleanItem
    let method: RemovalGate.Method
  }

  private func remove(_ removal: Removal) throws -> URL? {
    let request = RemovalGate.Request(
      path: removal.item.path, expected: removal.item.stamp.identity, method: removal.method)
    do { return try RemovalGate.remove(request) } catch let refusal as RemovalGate.Refusal {
      throw refusal
    } catch {
      guard removal.method == .permanent, removal.item.isFolder else { throw error }
      unlockFolders(removal.item.path)
      return try RemovalGate.remove(request)
    }
  }

  private func unlockFolders(_ path: String) {
    guard let tree = FileTree(.init(path: path, needsMetadata: true)) else { return }
    while let entry = tree.next() {
      guard entry.kind == .directory || entry.kind == .unreadableDirectory,
        let mode = entry.metadata?.st_mode, mode & S_IRWXU != S_IRWXU
      else { continue }
      chmod(entry.path, mode & 0o7777 | S_IRWXU)
    }
  }
}
