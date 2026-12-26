import Darwin
import Foundation

struct CleanFindings: Sendable {
  let source: CleanSource
  let items: [CleanItem]
  let notice: String?
  let finished: Bool
}

struct CleanScanner: Sendable {
  let scope: CleanScope
  let open: OpenPaths
  let images: MountedImages
  let checks: CleanContentChecks

  static let smallest: UInt64 = 1_000_000
  static let active: TimeInterval = 6 * 3_600
  private static let installers: Set<String> = ["dmg", "pkg", "mpkg", "xip"]
  private static let unfinished: Set<String> = ["download", "crdownload", "part", "partial"]
  private static let skippedFolders: Set<String> = [
    "node_modules", "DerivedData", "Pods", "venv", "__pycache__", "Backups.backupdb",
  ]
  private static let singlePackages: Set<String> = [
    "fcpbundle", "imovielibrary", "tvlibrary", "screenflow", "logicx", "band",
  ]
  private static let closedPackages: Set<String> = [
    "sparsebundle", "photoslibrary", "app", "musiclibrary", "framework", "xcodeproj",
    "xcworkspace", "backupbundle", "bundle", "utm", "vmwarevm", "pvm",
  ]
  private static let downloadedModels: Set<String> = [
    "huggingface", "whisper", "torch", "modelscope", "lm-studio", "ms-playwright", "puppeteer",
  ]

  func scan(_ source: CleanSource, publish: @Sendable (CleanFindings) -> Void) {
    var notice: String?
    let items: [CleanItem]
    switch source {
    case .trash: (items, notice) = trash()
    case .downloads: items = downloads()
    case .temporary: items = temporary()
    case .caches: items = caches()
    case .projects: items = projects()
    case .files:
      items = files { found in
        publish(.init(source: source, items: found, notice: nil, finished: false))
      }
    }
    guard !Task.isCancelled else { return }
    publish(.init(source: source, items: items, notice: notice, finished: true))
  }

  private struct Entry: Sendable {
    let path: String
    let metadata: stat

    var isFolder: Bool { metadata.st_mode & S_IFMT == S_IFDIR }
    var identity: FileIdentity { .init(device: metadata.st_dev, inode: metadata.st_ino) }
  }

  private func entry(_ path: String) -> Entry? {
    var info = stat()
    guard lstat(path, &info) == 0 else { return nil }
    let type = info.st_mode & S_IFMT
    guard type == S_IFREG || type == S_IFDIR else { return nil }
    return .init(path: path, metadata: info)
  }

  private func children(_ folder: String) -> [Entry] {
    guard ReviewFile.canonicalPath(folder) == folder else { return [] }
    let names = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
    return names.sorted().compactMap { entry(folder + "/" + $0) }
  }

  private struct Draft {
    let entry: Entry
    let category: CleanCategory
    let name: String
    let note: String
    let bytes: UInt64
    let newest: Date
    let lastUsed: Date
    var backing: [String] = []
    let preselected: Bool
    var needsOwnChoice = false
    var held: String?
    var removal: CleanItem.Removal = .path
  }

  private func item(_ draft: Draft) -> CleanItem? {
    let path = draft.entry.path
    guard !DriveKeptFolders.blocksRemoval(path), RemovalGate.protection(path) == nil else {
      return nil
    }
    let held =
      draft.held ?? images.volumes[path].map { "Open as “\($0)” · eject it first" }
      ?? open.use(path)
    return CleanItem(
      path: path, category: draft.category, name: draft.name, note: draft.note,
      bytes: draft.bytes, lastUsed: draft.lastUsed, isFolder: draft.entry.isFolder,
      stamp: .init(
        identity: draft.entry.identity, logicalBytes: draft.entry.metadata.st_size,
        newest: draft.newest),
      backing: CleanBacking(draft.backing), preselected: draft.preselected && held == nil,
      needsOwnChoice: draft.needsOwnChoice, held: held, removal: draft.removal)
  }

  private func age(_ date: Date) -> TimeInterval { scope.now.timeIntervalSince(date) }

  private struct Measured: Sendable {
    let entry: Entry
    let content: ContentReading
  }

  private struct Measurement {
    let entries: [Entry]
    let minimumBytes: UInt64
    let unusedFor: TimeInterval
  }

  private func measure(_ request: Measurement) -> [Measured] {
    let unusedSince = scope.now.addingTimeInterval(-request.unusedFor)
    return ConcurrentMap.run(
      .init(inputs: request.entries, workers: 4) { entry in
        guard !Task.isCancelled,
          let content = Self.content(.init(entry: entry, unusedSince: unusedSince)),
          content.bytes >= request.minimumBytes
        else { return nil }
        return .init(entry: entry, content: content)
      })
  }

  private struct ContentRequest {
    let entry: Entry
    let unusedSince: Date
  }

  private static func content(_ request: ContentRequest) -> ContentReading? {
    let entry = request.entry
    if entry.isFolder {
      return ContentReading.read(
        .init(
          path: entry.path, collectFilesFrom: Int64(smallest), unusedSince: request.unusedSince))
    }
    let modified = entry.metadata.modified
    guard !entry.metadata.isInCloudOnly, modified <= request.unusedSince else { return nil }
    return .init(
      bytes: entry.path.withCString {
        ReclaimableSize.of(.init(path: $0, metadata: entry.metadata))
      },
      newest: modified, entries: 1, holdsSocket: false, files: [])
  }

  private func measured(_ entry: Entry) -> ContentReading? {
    Self.content(.init(entry: entry, unusedSince: .distantFuture))
  }

  private func lastUsed(_ input: (path: String, newest: Date)) -> Date {
    (scope.usedOn(URL(fileURLWithPath: input.path)) + [input.newest]).max() ?? input.newest
  }

  private func location(_ path: String) -> String {
    let folder = (path as NSString).deletingLastPathComponent
    return (folder as NSString).abbreviatingWithTildeInPath
  }

  private func trash() -> ([CleanItem], String?) {
    var items: [CleanItem] = []
    var notice: String?
    for root in scope.trash {
      do { _ = try FileManager.default.contentsOfDirectory(atPath: root) } catch {
        let missing = (error as NSError).code == NSFileReadNoSuchFileError
        if !missing { notice = "The Trash is hidden until you allow Full Disk Access." }
        continue
      }
      let entries = children(root).filter { PathName.last($0.path) != ".DS_Store" }
      items += measure(.init(entries: entries, minimumBytes: 1, unusedFor: 0)).compactMap {
        item(
          .init(
            entry: $0.entry, category: .trash, name: PathName.last($0.entry.path),
            note: "In the Trash", bytes: $0.content.bytes, newest: $0.content.newest,
            lastUsed: lastUsed(($0.entry.path, $0.content.newest)), preselected: true))
      }
    }
    return (items, notice)
  }

  private struct Download {
    let entry: Entry
    let content: ContentReading
    let lastUsed: Date
  }

  private func downloads() -> [CleanItem] {
    let entries = scope.downloads.flatMap(children).filter {
      !PathName.last($0.path).hasPrefix(".") && scope.eligible($0.path)
    }
    let found = measure(.init(entries: entries, minimumBytes: Self.smallest, unusedFor: 0)).map {
      Download(
        entry: $0.entry, content: $0.content, lastUsed: lastUsed(($0.entry.path, $0.content.newest))
      )
    }
    let originals = checks.duplicates(
      .init(
        top: found.filter { !$0.entry.isFolder }.map(\.entry.path),
        nested: found.flatMap(\.content.files)))
    return found.compactMap { classify(.init(download: $0, original: originals[$0.entry.path])) }
  }

  private struct Classification {
    let download: Download
    let original: String?
  }

  private func classify(_ input: Classification) -> CleanItem? {
    let download = input.download
    let path = download.entry.path
    let ext = (path as NSString).pathExtension.lowercased()
    var category = CleanCategory.downloads
    var note = location(path)
    var backing: [String] = []
    var preselected = false
    if !download.entry.isFolder {
      if Self.unfinished.contains(ext) {
        guard age(download.lastUsed) >= scope.settledAfter else { return nil }
        (category, note, preselected) = (.temporary, "Unfinished download", true)
      } else if let original = input.original {
        category = .duplicates
        note = "Same as \((original as NSString).abbreviatingWithTildeInPath)"
        backing = [original]
        preselected = age(download.lastUsed) >= 3_600
      } else if Self.installers.contains(ext), CleanContentChecks.isDownloaded(path) {
        category = .installers
        preselected = age(download.lastUsed) >= 86_400
      } else if ext == "zip", let contents = checks.unpacked(path) {
        category = .unpacked
        note = Self.unpackedNote(.init(zip: path, contents: contents))
        backing = contents
        preselected = age(download.lastUsed) >= 3_600
      } else {
        switch ReviewFile.kind(path) {
        case "Video": category = .videos
        case "Archive / installer": category = .archives
        default: break
        }
      }
    }
    return item(
      .init(
        entry: download.entry, category: category, name: PathName.last(path),
        note: note + cloudNote(path), bytes: download.content.bytes,
        newest: download.content.newest, lastUsed: download.lastUsed, backing: backing,
        preselected: preselected))
  }

  private struct Unpacked {
    let zip: String
    let contents: [String]
  }

  private static func unpackedNote(_ input: Unpacked) -> String {
    let folder = ((input.contents.first ?? "") as NSString).deletingLastPathComponent
    if folder != (input.zip as NSString).deletingLastPathComponent {
      return "Unpacked in “\(PathName.last(folder))”"
    }
    guard input.contents.count == 1, let only = input.contents.first else {
      return "Unpacked next to it"
    }
    return "Unpacked in “\(PathName.last(only))”"
  }

  private func cloudNote(_ path: String) -> String {
    let values = try? URL(fileURLWithPath: path).resourceValues(forKeys: [.isUbiquitousItemKey])
    return values?.isUbiquitousItem == true ? " · also deletes it from iCloud" : ""
  }

  private struct Scratch {
    let name: String
    let note: String
  }

  private func temporary() -> [CleanItem] {
    var labels: [String: Scratch] = [:]
    var entries: [Entry] = []
    for child in scope.temporary.flatMap(children) {
      let name = PathName.last(child.path)
      guard child.metadata.st_uid == getuid(), !name.hasPrefix("."), !name.hasPrefix("com.apple."),
        name != "TemporaryItems"
      else { continue }
      guard name.hasPrefix("claude-"), child.isFolder else {
        labels[child.path] = .init(name: name, note: location(child.path))
        entries.append(child)
        continue
      }
      for project in children(child.path) where project.isFolder {
        for session in children(project.path) {
          labels[session.path] = .init(
            name: Self.projectName(PathName.last(project.path)),
            note: "AI agent scratch files · session \(PathName.last(session.path).prefix(8))")
          entries.append(session)
        }
      }
    }
    let found = measure(
      .init(entries: entries, minimumBytes: Self.smallest, unusedFor: Self.active))
    return found.compactMap { found in
      guard let label = labels[found.entry.path] else { return nil }
      return item(
        .init(
          entry: found.entry, category: .temporary, name: label.name, note: label.note,
          bytes: found.content.bytes, newest: found.content.newest, lastUsed: found.content.newest,
          preselected: age(found.content.newest) >= scope.settledAfter && !found.content.holdsSocket
        ))
    }
  }

  static func projectName(_ encoded: String) -> String {
    let user = NSUserName()
    var parts = encoded.split(separator: "-").map(String.init).filter { part in
      !(part.count >= 8 && part.allSatisfy(\.isHexDigit))
    }
    if parts.starts(with: ["Users", user]) { parts.removeFirst(2) }
    let name = parts.suffix(2).joined(separator: "-")
    return name.isEmpty ? encoded : name
  }

  private func caches() -> [CleanItem] {
    let owned = Set(scope.caches.map(\.path))
    return scope.caches.flatMap { folder in
      let entries = children(folder.path).filter {
        !owned.contains($0.path) && $0.metadata.st_uid == getuid()
      }
      return measure(
        .init(entries: entries, minimumBytes: Self.smallest, unusedFor: folder.minimumAge)
      ).compactMap { found in
        let name = PathName.last(found.entry.path)
        let isModel = Self.downloadedModels.contains(name.lowercased())
        return item(
          .init(
            entry: found.entry, category: .caches, name: name,
            note: isModel ? "Large download · fetched again when needed" : folder.note,
            bytes: found.content.bytes, newest: found.content.newest,
            lastUsed: found.content.newest,
            preselected: !isModel && age(found.content.newest) >= 86_400,
            held: (scope.openApps[name] ?? folder.owner.flatMap { scope.openApps[$0] })
              .map { "\($0) is open · quit it first" }))
      }
    }
  }

  private func projects() -> [CleanItem] {
    guard let candidates = scope.projectItems?(), !candidates.isEmpty, !Task.isCancelled else {
      return []
    }
    let linked = linkedDependencies()
    return candidates.compactMap { found in
      let project = found.item
      let content = found.content
      guard let entry = entry(project.path), content.bytes >= 10 * Self.smallest else { return nil }
      let used = project.lastActivityAt ?? project.dependencyInstalledAt ?? content.newest
      let isBuild = project.cleanupKind == .generatedBuildCache
      let user = linked.first {
        $0.target == project.path || $0.target.hasPrefix(project.path + "/")
      }
      return item(
        .init(
          entry: entry, category: isBuild ? .projects : .dependencies, name: project.name,
          note: isBuild ? "Build output · rebuilt next time" : "Reinstalled from its lockfile",
          bytes: content.bytes, newest: content.newest, lastUsed: used,
          preselected: scope.isStartup && age(used) >= (isBuild ? 86_400 : 30 * 86_400),
          held: user.map { "Also used by \(location($0.link))" } ?? found.blocker,
          removal: .project(project)))
    }
  }

  private struct DependencyLink {
    let link: String
    let target: String
  }

  private func linkedDependencies() -> [DependencyLink] {
    var links: [DependencyLink] = []
    for root in scope.linkRoots {
      guard let tree = FileTree(.init(path: root, needsMetadata: true)) else { continue }
      while !Task.isCancelled, let entry = tree.next() {
        let name = entry.name
        if entry.kind == .directory, name == "node_modules" || name == ".git" || entry.level > 7 {
          tree.skip(entry)
        } else if name == "node_modules", entry.kind == .other,
          entry.metadata.map({ $0.st_mode & S_IFMT == S_IFLNK }) == true,
          let target = ReviewFile.canonicalPath(entry.path)
        {
          links.append(.init(link: entry.path, target: target))
        }
      }
    }
    return links
  }

  private func files(_ partial: ([CleanItem]) -> Void) -> [CleanItem] {
    var items: [CleanItem] = []
    var published = Date.now
    for root in scope.files {
      guard let tree = FileTree(.init(path: root, needsMetadata: true)) else { continue }
      var repositories: [(level: Int, name: String)] = []
      while !Task.isCancelled, let entry = tree.next() {
        if Date.now.timeIntervalSince(published) > 1 {
          published = .now
          partial(items)
        }
        if entry.kind == .directoryEnd {
          if repositories.last?.level == entry.level { repositories.removeLast() }
          continue
        }
        if entry.kind == .directory {
          let path = entry.path
          let name = entry.name
          let ext = (name as NSString).pathExtension.lowercased()
          if Self.singlePackages.contains(ext) {
            tree.skip(entry)
            if let item = package(path) { items.append(item) }
          } else if (entry.level > 0 && name.hasPrefix("."))
            || Self.skippedFolders.contains(name) || Self.closedPackages.contains(ext)
          {
            tree.skip(entry)
          } else if access(path + "/.git", F_OK) == 0 {
            repositories.append((entry.level, name))
          }
          continue
        }
        guard entry.kind == .file, let metadata = entry.metadata,
          AllocatedSize.of(metadata) >= scope.minimumFileBytes,
          let item = large(
            .init(
              entry: .init(path: entry.path, metadata: metadata),
              repository: repositories.last?.name))
        else { continue }
        items.append(item)
      }
    }
    return items
  }

  private struct LargeFile {
    let entry: Entry
    let repository: String?
  }

  private func large(_ input: LargeFile) -> CleanItem? {
    let path = input.entry.path
    guard scope.eligible(path), (path as NSString).pathExtension.lowercased() != "sparseimage",
      let content = measured(input.entry), content.bytes >= scope.minimumFileBytes
    else { return nil }
    let category: CleanCategory =
      switch ReviewFile.kind(path) {
      case "Video": .videos
      case "Archive / installer": .archives
      default: .largeFiles
      }
    let project = input.repository.map { " · in the \($0) project" } ?? ""
    return item(
      .init(
        entry: input.entry, category: category, name: PathName.last(path),
        note: location(path) + project + cloudNote(path), bytes: content.bytes,
        newest: content.newest, lastUsed: lastUsed((path, content.newest)), preselected: false,
        needsOwnChoice: input.repository != nil))
  }

  private func package(_ path: String) -> CleanItem? {
    guard scope.eligible(path), let entry = entry(path), let content = measured(entry),
      content.bytes >= scope.minimumFileBytes
    else { return nil }
    return item(
      .init(
        entry: entry, category: .videos, name: PathName.last(path),
        note: "Editing project with its media · \(location(path))", bytes: content.bytes,
        newest: content.newest, lastUsed: lastUsed((path, content.newest)), preselected: false,
        needsOwnChoice: true))
  }
}
