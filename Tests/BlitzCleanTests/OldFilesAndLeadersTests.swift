import Foundation
import Testing

@testable import BlitzClean

struct PersonalTrashTests {
  private struct Fixture {
    let root: URL
    var downloads: URL { root.appendingPathComponent("Downloads") }
    var desktop: URL { root.appendingPathComponent("Desktop") }
  }

  private let now = Date(timeIntervalSince1970: 1_790_000_000)
  private var old: Date { now.addingTimeInterval(-300 * 86_400) }

  private func fixture() throws -> Fixture {
    let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
      .appendingPathComponent("old-files-test-\(UUID())")
    let fixture = Fixture(root: root)
    for folder in [fixture.downloads, fixture.desktop] {
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    return fixture
  }

  private func write(_ url: URL, modified: Date) throws {
    try FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(repeating: 1, count: 8_192).write(to: url)
    try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: url.path)
  }

  @Test func undoPutsTrashedItemsBackWithoutOverwriting() throws {
    let fixture = try fixture()
    defer { try? FileManager.default.removeItem(at: fixture.root) }
    let trash = fixture.root.appendingPathComponent("Trash")
    try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
    let original = fixture.downloads.appendingPathComponent("a.pdf")
    let replaced = fixture.downloads.appendingPathComponent("b.pdf")
    try write(trash.appendingPathComponent("a.pdf"), modified: old)
    try write(trash.appendingPathComponent("b.pdf"), modified: old)
    try write(replaced, modified: now)
    let restored = PersonalTrash.restore([
      .init(original: original.path, trashed: trash.appendingPathComponent("a.pdf")),
      .init(original: replaced.path, trashed: trash.appendingPathComponent("b.pdf")),
    ])
    #expect(restored == 1)
    #expect(FileManager.default.fileExists(atPath: original.path))
    #expect(FileManager.default.fileExists(atPath: trash.appendingPathComponent("b.pdf").path))
  }

  @Test func checkupOffersPersonalFilesForReviewOnly() {
    var progress = AuditProgress()
    progress.begin(at: now)
    progress.finish(.init(check: .files, warnings: [], date: now))
    let findings = AuditFindings(
      progress: progress,
      cleanup: .init(
        .init(items: [], dockerBytes: 0, hasSkippedLocations: false, dockerUnavailable: false)),
      quickBytes: 0, canClean: false, pressure: .checking, detachedCount: 0, detachedBytes: 0,
      recoveryCount: 0, personalBytes: 3_000_000_000)
    let finding = findings.recommendations.first { $0.id == "files" }
    #expect(finding?.action == .clean)
    #expect(finding?.reward == 3_000_000_000)
  }
}

struct ResourceLeaderTests {
  private let start = Date(timeIntervalSince1970: 1_790_000_000)

  private func sample(_ offset: TimeInterval, cpu: Double, lead: ResourceLead?) -> ResourceSample {
    ResourceSample(
      date: start.addingTimeInterval(offset), cpu: cpu, memory: 0.5, cpuLead: lead,
      memoryLead: nil)
  }

  @Test func helpersCountTowardTheirApp() {
    let previous = [
      CPUCounter(id: 1, name: "Renderer", start: 1, ticks: 0, footprint: 0, group: "Chrome"),
      CPUCounter(id: 2, name: "GPU", start: 1, ticks: 0, footprint: 0, group: "Chrome"),
      CPUCounter(id: 3, name: "node", start: 1, ticks: 0, footprint: 0, group: "node"),
    ]
    let current = [
      CPUCounter(id: 1, name: "Renderer", start: 1, ticks: 600, footprint: 400, group: "Chrome"),
      CPUCounter(id: 2, name: "GPU", start: 1, ticks: 600, footprint: 400, group: "Chrome"),
      CPUCounter(id: 3, name: "node", start: 1, ticks: 1_000, footprint: 700, group: "node"),
    ]
    let leads = CPUProcessReader.leads(
      .init(previous: previous, current: current, seconds: 1, nanosecondsPerTick: 1_000_000))
    #expect(leads.cpu?.name == "Chrome")
    #expect(leads.cpu.map { abs($0.value - 120) < 0.001 } == true)
    #expect(leads.memory == ResourceLead(name: "Chrome", value: 800))
  }

  @Test func appBundlesAndClaudeVersionsGetReadableNames() {
    let chrome =
      "/Applications/Google Chrome.app/Contents/Frameworks/Helpers/Google Chrome Helper.app"
      + "/Contents/MacOS/Google Chrome Helper"
    #expect(
      CPUProcessReader.group(.init(executable: chrome, name: "Google Chrome He", project: "x"))
        == "Google Chrome")
    #expect(
      CPUProcessReader.group(
        .init(
          executable: "/Users/me/.local/share/claude/versions/2.1.90", name: "2.1.90",
          project: nil)) == "Claude Code")
    #expect(
      CPUProcessReader.group(
        .init(executable: "/opt/homebrew/bin/node", name: "node", project: "affonso"))
        == "node · affonso")
    #expect(
      CPUProcessReader.group(
        .init(executable: "/opt/homebrew/bin/node", name: "node", project: nil))
        == "node")
  }

  @Test func projectNamesComeFromTheRepositoryRoot() throws {
    let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
      .appendingPathComponent("leader-\(UUID())/shop")
    defer { try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }
    try FileManager.default.createDirectory(
      at: root.appendingPathComponent(".git"), withIntermediateDirectories: true)
    try FileManager.default.createDirectory(
      at: root.appendingPathComponent("apps/web"), withIntermediateDirectories: true)
    #expect(ProjectNameCache.resolve(root.appendingPathComponent("apps/web").path) == "shop")
  }

  @Test func archiveKeepsTheSpikeAndWhoCausedIt() {
    var history = ResourceHistory.persisted
    let now = Date.now
    let old = now.addingTimeInterval(-3_600)
    let bucket = Double(Int(old.timeIntervalSince1970 / 300)) * 300
    let base = Date(timeIntervalSince1970: bucket + 10)
    history.restore([
      .init(
        date: base, cpu: 0.95, memory: 0.4, cpuLead: .init(name: "Xcode", value: 700),
        memoryLead: .init(name: "Xcode", value: 1)),
      .init(
        date: base.addingTimeInterval(60), cpu: 0.1, memory: 0.8,
        cpuLead: .init(name: "Finder", value: 3), memoryLead: .init(name: "Chrome", value: 9)),
      .init(date: now, cpu: 0.1, memory: 0.5),
    ])
    let archived = history.samples.first!
    #expect(archived.cpu == 0.95)
    #expect(archived.cpuLead?.name == "Xcode")
    #expect(archived.memory == 0.8)
    #expect(archived.memoryLead?.name == "Chrome")
  }

  @Test func ranksByPeakAndTotalsLeadTime() {
    let samples = [
      sample(0, cpu: 0.3, lead: .init(name: "Chrome", value: 80)),
      sample(2, cpu: 0.9, lead: .init(name: "Xcode", value: 650)),
      sample(4, cpu: 0.3, lead: .init(name: "Chrome", value: 90)),
      sample(6, cpu: 0.3, lead: .init(name: "Chrome", value: 85)),
      sample(8, cpu: 0.3, lead: nil),
    ]
    let leaders = ResourceLeaders.rank(.init(samples: samples, kind: .cpu, seconds: 3_600))
    #expect(leaders.map(\.name) == ["Xcode", "Chrome"])
    #expect(leaders[0].systemAtPeak == 0.9)
    #expect(leaders[1].peak == 90)
    #expect(leaders[1].leadDuration == 6)
  }

  @Test func oldHistoryFilesWithoutLeadsStillLoad() throws {
    let json = Data(#"[{"date":800000000,"cpu":0.2,"memory":0.4}]"#.utf8)
    let samples = try JSONDecoder().decode([ResourceSample].self, from: json)
    #expect(samples.first?.cpuLead == nil)
  }
}

struct SidebarInsightTests {
  private func snapshot(cpu: Double, diskFree: UInt64) -> SystemSnapshot {
    let gib: UInt64 = 1 << 30
    return SystemSnapshot(
      .init(
        diskAvailable: diskFree * gib, diskTotal: 494 * gib, ramAvailable: 12 * gib,
        ramTotal: 39 * gib, memoryPressure: .normal, cpuUsage: cpu, thermalStatus: .nominal,
        updatedAt: .now))
  }

  @Test func namesWhatIsBusyAndFlagsOnlyProblems() {
    let insights = SidebarInsights.make(
      .init(
        snapshot: snapshot(cpu: 1, diskFree: 6), memoryTone: .good,
        leads: .init(
          cpu: .init(name: "Google Chrome", value: 409),
          memory: .init(name: "ChatGPT", value: 12e9)),
        pressure: .checking, recoveryCount: 2, projectProcesses: [], leftoverCount: 0))
    #expect(insights[.cpu]?.text == "100% · Chrome")
    #expect(insights[.cpu]?.needsAttention == true)
    #expect(insights[.memory]?.text.hasSuffix("· ChatGPT") == true)
    #expect(insights[.memory]?.needsAttention == false)
    #expect(insights[.storage]?.needsAttention == true)
    #expect(insights[.recovery] == .init(text: "2 not responding", tone: .warning))
    #expect(insights[.overview] == nil)
    #expect(insights[.projects]?.text == "None running")
  }

  @Test func usesTheNewestRecordedLeads() {
    let now = Date.now
    let leads = SidebarInsights.latestLeads([
      .init(
        date: now, cpu: 0.2, memory: 0.5, cpuLead: .init(name: "Xcode", value: 300),
        memoryLead: nil),
      .init(date: now.addingTimeInterval(2), cpu: 0.2, memory: 0.5),
    ])
    #expect(leads.cpu?.name == "Xcode")
    #expect(leads.memory == nil)
  }
}

struct BackgroundCostTests {
  private let group = ResourceGroup(
    id: "node", name: "node", owner: "Terminal", project: nil, processCount: 1,
    memoryBytes: 1, unknownMemoryCount: 0)

  private func incident(_ input: (kind: String, age: TimeInterval, now: Date)) -> MemoryIncident {
    MemoryIncident(
      id: UUID(), date: input.now.addingTimeInterval(-input.age), kind: input.kind,
      detail: "", sample: nil, apps: [], resources: [group])
  }

  @Test
  func routineSamplesDropProcessDetailAfterAnHourButIncidentsKeepIt() {
    let now = Date.now
    var history = MemoryIncidentHistory()
    history.append(incident((kind: "sample", age: 7_200, now: now)))
    history.append(incident((kind: "pressure", age: 7_200, now: now)))
    history.append(incident((kind: "sample", age: 60, now: now)))
    history.append(incident((kind: "sample", age: 0, now: now)))
    #expect(history.events.map { $0.resources != nil } == [false, true, true, true])
  }

  @Test
  func historyStampChangesOnlyWhenTheFileChanges() throws {
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("stamp-test-\(UUID())/cleanup-history.json")
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let store = CleanupHistoryStore(url: url)
    #expect(store.stamp() == nil)
    try store.save(CleanupLedger())
    let first = store.stamp()
    #expect(first != nil)
    #expect(store.stamp() == first)
    var ledger = CleanupLedger()
    ledger.record(
      CleanupWin(
        id: "a", date: .now, title: "Removed", paths: ["/tmp/a"], before: nil, after: nil,
        bytes: 1))
    try store.save(ledger)
    #expect(store.stamp() != first)
  }

  @Test
  func processIdentityIsReadOncePerProcessLifetime() {
    let cache = ProcessGroupCache()
    let key = ProcessGroupCache.Key(pid: 42, start: 7)
    #expect(cache.identity(key) == nil)
    #expect(cache.store(.init(key: key, identity: nil)) == nil)
    let stored = cache.store(
      .init(
        key: key,
        identity: .init(name: "node", executable: "/usr/local/bin/node", group: "node · app")
      ))
    #expect(stored?.group == "node · app")
    #expect(cache.identity(key)?.name == "node")
    #expect(cache.identity(.init(pid: 42, start: 8)) == nil)
  }
}

struct PressurePublishingTests {
  private func assessment(_ input: (risk: MemoryRisk, seconds: TimeInterval)) -> PressureAssessment
  {
    PressureAssessment(
      risk: input.risk, limit: .memory, title: input.risk == .normal ? "Fine" : "Short",
      detail: "Swap \(input.seconds)", action: "", date: Date(timeIntervalSince1970: input.seconds))
  }

  @Test
  func backgroundSkipsUnchangedReadingsButNeverAChangedVerdict() {
    let shown = assessment((risk: .normal, seconds: 100))
    #expect(!shown.publishes(.init(next: assessment((risk: .normal, seconds: 102)), active: false)))
    #expect(shown.publishes(.init(next: assessment((risk: .normal, seconds: 102)), active: true)))
    #expect(shown.publishes(.init(next: assessment((risk: .warning, seconds: 102)), active: false)))
    #expect(shown.publishes(.init(next: assessment((risk: .normal, seconds: 106)), active: false)))
  }
}
