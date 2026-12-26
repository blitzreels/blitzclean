import Foundation

enum DeveloperLocations {
  static func projectRoots(home: String) -> [String] {
    let folders = [
      "dev", "Developer", "Projects", "Documents", "worktrees", ".t3/worktrees",
      ".codex/worktrees", ".claude/worktrees",
    ]
    return Array(Set(folders.map { home + "/" + $0 } + additionalProjectRoots)).sorted()
  }

  static var additionalProjectRoots: [String] {
    UserDefaults.standard.stringArray(forKey: "locations.projectRoots") ?? []
  }
}
