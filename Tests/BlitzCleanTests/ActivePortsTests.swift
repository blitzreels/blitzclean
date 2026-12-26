import Darwin
import Foundation
import Testing

@testable import BlitzClean

struct ActivePortsTests {
  @Test func readsPortsAndWhetherOtherDevicesReachThem() throws {
    let listeners = try #require(
      PortListing.listeners(
        "p10\ncnode\nf1\nn127.0.0.1:3000\nf2\nn[::1]:3000\np11\ncjelly\nf3\nn*:8096\n"))
    #expect(PortListing.ports(listeners) == [10: [3000], 11: [8096]])
    #expect(Set(listeners.filter(\.isShared).map(\.port)) == [8096])
    #expect(PortListing.listeners("garbage") == nil)
  }

  @Test func namesWhoOwnsAPort() {
    func owner(
      _ path: String, parent: Int32 = 400, managed: Bool = false, startedBy: String? = "/bin/zsh"
    ) -> PortOwner {
      PortOwner.of(
        .init(
          executable: path, parentExecutable: startedBy, parentProcessID: parent,
          isManaged: managed,
          apps: ["/Applications/Notion.app"]))
    }
    #expect(
      owner("/System/Library/CoreServices/ControlCenter.app/Contents/MacOS/ControlCenter") == .macOS
    )
    #expect(
      owner("/Applications/Notion.app/Contents/Frameworks/Helper.app/Contents/MacOS/Helper")
        == .app("/Applications/Notion.app"))
    #expect(
      owner(
        "/opt/homebrew/Frameworks/Python.framework/Versions/3.13/Resources/Python.app/Contents/MacOS/Python"
      )
        == .process)
    #expect(owner("/opt/homebrew/bin/postgres", parent: 1, managed: true) == .service)
    #expect(owner("/opt/homebrew/bin/adb", parent: 1) == .process)
    #expect(owner("/opt/homebrew/bin/node") == .process)
    #expect(
      owner(
        "/opt/homebrew/bin/cloudflared",
        startedBy: "/Applications/Notion.app/Contents/MacOS/Notion")
        == .helper("/Applications/Notion.app"))
    #expect(
      owner("/opt/homebrew/bin/node", startedBy: "/Applications/Closed.app/Contents/MacOS/Closed")
        == .process)
  }

  @Test func asksBeforeStoppingAppsAndServicesOnly() throws {
    let process = try holder(.process)
    let service = try holder(.service)
    let app = try holder(.app("/Applications/Notion.app"))
    let helper = try holder(.helper("/Applications/Notion.app"))
    #expect(!PortStopReview(holders: [process], force: false).needsConfirmation)
    #expect(PortStopReview(holders: [process], force: true).needsConfirmation)
    #expect(PortStopReview(holders: [service], force: false).needsConfirmation)
    #expect(PortStopReview(holders: [app], force: false).needsConfirmation)
    #expect(PortStopReview(holders: [helper], force: false).needsConfirmation)
    #expect(PortStopReview(holders: [helper], force: false).message.hasPrefix("Notion started it"))
    #expect(PortStopReview(holders: [process, process], force: false).title == "Stop 2 servers?")
  }

  @Test func saysWhatHappenedToEachPort() throws {
    let holder = try holder(.process)
    #expect(ActivePortsModel.message([(holder, .closed)]) == "Ports 3000 and 3001 are free.")
    #expect(
      ActivePortsModel.message([(holder, .reopened(by: "node"))])
        == "server stopped, but node opened port 3000 again. Stop what restarts it.")
    #expect(ActivePortsModel.message([(holder, .stillOpen)]).contains("Force Quit"))
  }

  @Test func findsARealPortAndFreesIt() async throws {
    let port = try freePort()
    let server = try TestProcesses.start(
      .init(executable: "/usr/bin/nc", arguments: ["-lk", "127.0.0.1", String(port)]))
    defer { server.stop() }
    #expect(await eventually { self.listening(on: port) == server.processID })
    let found = try #require(
      DevProcessScanner().snapshot().ports.first { $0.ports.contains(port) })
    #expect(found.processID == server.processID)
    #expect(found.owner == .process)
    #expect(!found.isShared)
    #expect(await PortStopper.stop(.init(holder: found, force: false)) == .closed)
    #expect(listening(on: port) == nil)
    guard case .refused = await PortStopper.stop(.init(holder: found, force: false)) else {
      Issue.record("A closed port must not be stopped twice")
      return
    }
  }

  @Test func printsPortsWhenRequested() {
    guard ProcessInfo.processInfo.environment["BLITZCLEAN_LIVE_PORTS"] != nil else { return }
    for holder in DevProcessScanner().snapshot().ports {
      print(
        holder.ports, holder.title, holder.owner, holder.isShared ? "shared" : "",
        holder.directory ?? "")
    }
  }

  private func holder(_ owner: PortOwner) throws -> PortHolder {
    .init(
      identity: try #require(DevProcessIdentity.read(getpid())), name: "server", owner: owner,
      directory: nil, ports: [3000, 3001], isShared: false, memoryBytes: 1)
  }

  private func listening(on port: Int) -> Int32? {
    let read = DeveloperCommand.run(ProcessCommands.listeningPorts)
      .readMatches(PortListing.listeners)
    return (try? read.get())?.first { $0.port == port }?.processID
  }

  private func freePort() throws -> Int {
    let descriptor = socket(AF_INET, SOCK_STREAM, 0)
    defer { close(descriptor) }
    var address = sockaddr_in()
    address.sin_family = sa_family_t(AF_INET)
    address.sin_addr.s_addr = inet_addr("127.0.0.1")
    var length = socklen_t(MemoryLayout<sockaddr_in>.size)
    let bound = withUnsafeMutablePointer(to: &address) { pointer in
      pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        bind(descriptor, $0, length) == 0 && getsockname(descriptor, $0, &length) == 0
      }
    }
    try #require(bound)
    return Int(UInt16(bigEndian: address.sin_port))
  }
}

struct MoleToolsTests {
  @Test func readsTheInstalledVersion() {
    #expect(MoleInstall.version("\nMole version 1.77.0\nmacOS: 27.2\n") == "1.77.0")
    #expect(MoleInstall.version("command not found") == nil)
  }

  @Test func quotesTheCommandAndRemovesItsOwnFile() {
    let script = MoleInstall(path: "/opt/it's/mo", version: "1").script(["slim", "--dry-run"])
    #expect(script.contains("rm -- \"$0\""))
    #expect(script.contains("'/opt/it'\\''s/mo' 'slim' '--dry-run'"))
  }

  @Test func onlyToolsWithoutTheirOwnListAskFirst() {
    #expect(MoleTool.allCases.filter(\.startsAtOnce) == [.clean, .optimize])
  }
}
