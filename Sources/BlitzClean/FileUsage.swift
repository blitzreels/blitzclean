import CoreServices
import Foundation

enum FileUsage {
  static func dates(_ url: URL) -> [Date] {
    let values = try? url.resourceValues(forKeys: [
      .addedToDirectoryDateKey, .creationDateKey, .contentModificationDateKey,
    ])
    return [
      values?.addedToDirectoryDate ?? values?.creationDate, values?.contentModificationDate,
      lastOpened(url.path),
    ].compactMap { $0 }
  }

  private static func lastOpened(_ path: String) -> Date? {
    guard let item = MDItemCreate(kCFAllocatorDefault, path as CFString) else { return nil }
    return MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
  }
}
