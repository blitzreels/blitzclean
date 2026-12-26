import Foundation

struct TrashedItem: Sendable {
  let original: String
  let trashed: URL?
}

enum PersonalTrash {
  /// Puts items back where they were, unless something new now occupies that path.
  static func restore(_ items: [TrashedItem]) -> Int {
    var restored = 0
    for item in items {
      guard let trashed = item.trashed,
        FileManager.default.fileExists(atPath: trashed.path),
        !FileManager.default.fileExists(atPath: item.original)
      else { continue }
      do {
        try FileManager.default.moveItem(at: trashed, to: URL(fileURLWithPath: item.original))
        restored += 1
      } catch { continue }
    }
    return restored
  }
}
