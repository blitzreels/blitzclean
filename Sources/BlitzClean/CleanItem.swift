import Foundation

enum CleanCategory: String, CaseIterable, Codable, Sendable {
  case trash, temporary, installers, unpacked, duplicates, caches, dependencies, projects
  case downloads, videos, archives, largeFiles

  static let safe = allCases.filter { !$0.isPersonal }
  static let personal = allCases.filter(\.isPersonal)
  static let automatic: Set<Self> = [.temporary, .caches, .dependencies, .projects]

  var isPersonal: Bool {
    switch self {
    case .downloads, .videos, .archives, .largeFiles: true
    default: false
    }
  }

  var title: String {
    switch self {
    case .trash: "Trash"
    case .temporary: "Temporary files"
    case .installers: "Downloaded installers"
    case .unpacked: "Zips you already unpacked"
    case .duplicates: "Duplicate downloads"
    case .caches: "Caches"
    case .dependencies: "node_modules"
    case .projects: "Project build files"
    case .downloads: "Downloads and Desktop"
    case .videos: "Videos"
    case .archives: "Zips and disk images"
    case .largeFiles: "Other large files"
    }
  }

  var detail: String {
    switch self {
    case .trash: "Already deleted, still using space"
    case .temporary: "Scratch files left by apps, builds and AI agents"
    case .installers: "Apps you installed keep working without them"
    case .unpacked: "Every file inside was checked against its unpacked copy"
    case .duplicates: "Same content as another file you keep"
    case .caches: "Apps and tools make them again when needed"
    case .dependencies: "Your package manager installs them again from the lockfile"
    case .projects: "Build output your tools make again"
    case .downloads: "Everything else in your Downloads and Desktop folders"
    case .videos: "Large videos, and any in Downloads"
    case .archives: "Large ones, and any in Downloads"
    case .largeFiles: "Any other file over 50 MB"
    }
  }

  var sources: Set<CleanSource> {
    switch self {
    case .trash: [.trash]
    case .temporary: [.temporary, .downloads]
    case .installers, .unpacked, .duplicates, .downloads: [.downloads]
    case .caches: [.caches]
    case .dependencies, .projects: [.projects]
    case .videos, .archives: [.downloads, .files]
    case .largeFiles: [.files]
    }
  }

  var symbol: String {
    switch self {
    case .trash: "trash"
    case .temporary: "hourglass"
    case .installers: "arrow.down.app"
    case .unpacked: "archivebox"
    case .duplicates: "doc.on.doc"
    case .caches: "sparkles"
    case .dependencies: "shippingbox"
    case .projects: "hammer"
    case .downloads: "arrow.down.circle"
    case .videos: "film"
    case .archives: "doc.zipper"
    case .largeFiles: "doc"
    }
  }
}

struct CleanBacking: Equatable, Sendable {
  static let none = Self([])

  let files: [ReviewFile]
  private let tree: Set<String>

  init(_ files: [ReviewFile]) {
    self.files = files
    var tree: Set<String> = []
    for file in files {
      var path = file.path[...]
      while path.count > 1, tree.insert(String(path)).inserted {
        guard let slash = path.lastIndex(of: "/") else { break }
        path = path[..<slash]
      }
    }
    self.tree = tree
  }

  var isUnchanged: Bool { files.allSatisfy(\.isUnchanged) }

  func uses(_ path: String) -> Bool { tree.contains(path) }
}

struct CleanItem: Identifiable, Equatable, Sendable {
  enum Removal: Equatable, Sendable {
    case path
    case project(StorageItem)
  }

  struct Stamp: Equatable, Sendable {
    let identity: FileIdentity
    let logicalBytes: Int64
    let newest: Date
  }

  let path: String
  let category: CleanCategory
  let name: String
  let note: String
  let bytes: UInt64
  let lastUsed: Date
  let isFolder: Bool
  let stamp: Stamp
  let backing: CleanBacking
  let preselected: Bool
  let needsOwnChoice: Bool
  let held: String?
  let removal: Removal

  var id: String { path }

  func dependsOn(_ other: CleanItem) -> Bool {
    other.path != path && backing.uses(other.path)
  }
}

enum CleanAge: Int, CaseIterable, Identifiable, Sendable {
  case month = 30
  case quarter = 90
  case halfYear = 180

  var id: Int { rawValue }
  var title: String {
    switch self {
    case .month: "30 days"
    case .quarter: "3 months"
    case .halfYear: "6 months"
    }
  }

  struct Check {
    let item: CleanItem
    let now: Date
  }

  func covers(_ check: Check) -> Bool {
    check.item.lastUsed < check.now.addingTimeInterval(-Double(rawValue) * 86_400)
  }
}
