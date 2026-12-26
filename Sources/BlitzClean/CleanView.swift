import SwiftUI

struct CleanView: View {
  @ObservedObject var model: CleanModel
  let drives: [StorageDrive]
  let onDeveloper: () -> Void
  let onOpen: (CleanPage) -> Void
  let onThinSnapshots: () -> Void
  @State private var expanded: Set<CleanCategory> = []
  @State private var review: CleanRun?
  @State private var swapBytes: UInt64 = 0
  @State private var mole: MoleInstall?
  @State private var moleRun: MoleTool?
  @State private var moleProblem: String?
  private static let swapWorthShowing: UInt64 = 5_000_000_000

  var body: some View {
    let shelf = model.shelf
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 20) {
        header(shelf)
        if let report = model.report {
          CleanReportCard(
            report: report, onThinSnapshots: onThinSnapshots, onUndo: { model.undo(report) },
            onDismiss: model.dismissReport)
        }
        if model.volume == CleanModel.startup, swapBytes >= Self.swapWorthShowing {
          CleanSwapCard(bytes: swapBytes) { onOpen(.memory) }
        }
        section(.init(title: "Safe to delete", categories: CleanCategory.safe, shelf: shelf)) {
          Text("Selected for you").font(BlitzType.caption).foregroundStyle(BlitzUI.tertiaryText)
        }
        section(.init(title: "Your files", categories: CleanCategory.personal, shelf: shelf)) {
          ageChips
        }
        if model.volume == CleanModel.startup {
          CleanAutomaticCard()
          if let mole {
            MoleCard(
              install: mole, onRun: { moleRun = $0 }, onProblem: { moleProblem = $0 })
            if let moleProblem { BlitzStatusLine(text: moleProblem, tone: .warning) }
          }
          HStack(spacing: 4) {
            Text("Simulators, Docker, worktrees and the removal log are in")
              .foregroundStyle(BlitzUI.tertiaryText)
            Button("Developer", action: onDeveloper).buttonStyle(.plain)
              .foregroundStyle(BlitzUI.supportingText).blitzPointingHand()
          }.font(BlitzType.caption)
        }
      }.padding(BlitzUI.pagePadding)
    }
    .safeAreaInset(edge: .bottom, spacing: 0) {
      if let review {
        let content = CleanConfirmation(review)
        BlitzConfirmation(
          title: content.title, message: content.message, confirmTitle: content.confirmTitle,
          onConfirm: {
            self.review = nil
            model.clean(review)
          }, onCancel: { self.review = nil })
      } else if let tool = moleRun, let mole {
        BlitzConfirmation(
          title: "Run \(tool.title) with Mole?",
          message: tool == .clean
            ? "Mole starts right away in Terminal and deletes what its preview lists. It does not ask item by item."
            : "Mole starts right away in Terminal and may ask for your password.",
          confirmTitle: "Open Mole",
          onConfirm: {
            moleRun = nil
            do { try mole.open([tool.rawValue]) } catch {
              moleProblem = "Couldn't open Terminal: \(error.localizedDescription)"
            }
          }, onCancel: { moleRun = nil })
      } else {
        CleanActionBar(model: model) { method in
          review = .init(
            volume: model.volume, items: model.selectedItems, method: method, isAutomatic: false)
        }
      }
    }
    .task { model.scanIfNeeded(model.volume) }
    .task { mole = await Task.detached(priority: .utility) { MoleInstall.find() }.value }
    .task {
      while !Task.isCancelled {
        swapBytes = DriveCapacity.swapBytes()
        try? await Task.sleep(for: .seconds(5))
      }
    }
    .onChange(of: drives, initial: true) {
      if model.volume != CleanModel.startup, !drives.isEmpty,
        !drives.contains(where: { $0.path == model.volume })
      {
        model.show(CleanModel.startup)
      }
    }
  }

  private var choices: [StorageDrive] {
    drives.filter {
      $0.path == CleanModel.startup || $0.path == model.volume || ($0.browsable && $0.canBeCleaned)
    }
  }

  private func header(_ shelf: CleanShelf) -> some View {
    HStack(spacing: 12) {
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 2) {
          ForEach(choices) { drive in
            BlitzChip(
              title: drive.path == CleanModel.startup ? "This Mac" : drive.name,
              symbol: drive.internalDisk ? "internaldrive" : "externaldrive",
              isSelected: drive.path == model.volume, action: { model.show(drive.path) })
          }
        }.blitzChipGroup()
      }.fixedSize(horizontal: false, vertical: true).disabled(model.isBusy)
      Spacer(minLength: 8)
      HStack(spacing: 8) {
        if model.isScanning { ProgressView().controlSize(.small) }
        Text(status(shelf)).font(BlitzType.caption).foregroundStyle(BlitzUI.secondaryText)
          .lineLimit(1)
      }
      Button("Rescan") { model.scan(model.volume) }.blitzButton(.secondary)
        .disabled(model.isScanning || model.isBusy)
    }
  }

  private func status(_ shelf: CleanShelf) -> String {
    if model.isScanning {
      let left = CleanSource.allCases.filter(shelf.pending.contains).map(\.label)
      return left.isEmpty || left.count > 2
        ? "Checking…" : "Checking " + left.formatted(.list(type: .and)) + "…"
    }
    guard let date = shelf.scannedAt else { return "Not checked yet" }
    return Date.now.timeIntervalSince(date) < 60
      ? "Checked just now" : "Checked \(date.formatted(.relative(presentation: .named)))"
  }

  private var ageChips: some View {
    HStack(spacing: 8) {
      Text("Select unused for").font(BlitzType.caption).foregroundStyle(BlitzUI.tertiaryText)
      HStack(spacing: 2) {
        ForEach(CleanAge.allCases) { age in
          BlitzChip(
            title: age.title, symbol: "calendar", isSelected: model.matches(age),
            action: { model.chooseUnused(age) })
        }
        BlitzChip(
          title: "None", symbol: "xmark",
          isSelected: !model.selectedItems.contains { $0.category.isPersonal },
          action: model.clearPersonal)
      }.blitzChipGroup()
    }.disabled(model.isBusy)
  }

  private struct Section {
    let title: String
    let categories: [CleanCategory]
    let shelf: CleanShelf
  }

  private func section(_ section: Section, @ViewBuilder trailing: @escaping () -> some View)
    -> some View
  {
    let covered = section.categories.filter(section.shelf.covers)
    let rows = covered.filter {
      section.shelf.isChecking($0) || !model.items($0).isEmpty
    }
    let empty = covered.filter { !rows.contains($0) && !section.shelf.isBlocked($0) }
    return VStack(alignment: .leading, spacing: 10) {
      BlitzSectionHeader(title: section.title, count: nil, trailing: trailing)
      ForEach(section.shelf.notices, id: \.self) { notice in
        if section.categories == CleanCategory.safe {
          HStack(spacing: 12) {
            BlitzStatusLine(text: notice, tone: .warning)
            Button("Allow access") { onOpen(.settings) }.blitzButton(.secondary)
          }
        }
      }
      if !rows.isEmpty {
        VStack(spacing: 0) {
          ForEach(rows, id: \.self) { category in
            CleanCategoryRows(
              category: category, items: model.items(category),
              isChecking: section.shelf.isChecking(category), model: model,
              isExpanded: Binding(
                get: { expanded.contains(category) },
                set: { if $0 { expanded.insert(category) } else { expanded.remove(category) } }))
            if category != rows.last { BlitzRowDivider(leading: 0) }
          }
        }.blitzTable()
      }
      if !empty.isEmpty {
        Text("Nothing in " + empty.map(\.title).formatted(.list(type: .and)))
          .font(BlitzType.caption).foregroundStyle(BlitzUI.tertiaryText)
      }
    }
  }
}

private struct CleanCategoryRows: View {
  let category: CleanCategory
  let items: [CleanItem]
  let isChecking: Bool
  @ObservedObject var model: CleanModel
  @Binding var isExpanded: Bool
  @State private var showsAll = false
  private static let limit = 10

  private var choosable: [CleanItem] { items.filter { model.selection.reason($0) == nil } }
  private var suggested: [CleanItem] {
    let preselected = choosable.filter(\.preselected)
    return preselected.isEmpty ? choosable : preselected
  }

  var body: some View {
    let selected = items.filter(model.selection.contains)
    VStack(spacing: 0) {
      header(selected)
      if isExpanded, !items.isEmpty {
        let visible = showsAll ? items : Array(items.prefix(Self.limit))
        LazyVStack(spacing: 0) {
          ForEach(visible) { item in
            BlitzRowDivider(leading: 46)
            CleanItemRow(item: item, model: model)
          }
        }
        if items.count > Self.limit || selected.count < choosable.count {
          HStack(spacing: 8) {
            if items.count > Self.limit {
              BlitzShowAllButton(total: items.count, noun: "items", isExpanded: $showsAll)
            }
            if selected.count < choosable.count {
              Button("Select all") { model.choose(.init(items: choosable, isSelected: true)) }
                .blitzButton(.quiet).controlSize(.small).disabled(model.isBusy)
            }
          }.padding(.vertical, 8)
        }
      }
    }
  }

  private func header(_ selected: [CleanItem]) -> some View {
    HStack(spacing: 12) {
      Toggle(
        isOn: Binding(
          get: { !selected.isEmpty },
          set: { _ in
            model.choose(
              selected.isEmpty
                ? .init(items: suggested, isSelected: true)
                : .init(items: selected, isSelected: false))
          })
      ) { Text("Select \(category.title)") }
      .toggleStyle(
        BlitzCheckboxStyle(showsLabel: false, isMixed: selected.count < choosable.count)
      )
      .disabled(choosable.isEmpty || model.isBusy)
      Button {
        withAnimation(.easeOut(duration: 0.16)) { isExpanded.toggle() }
      } label: {
        HStack(spacing: 12) {
          Image(systemName: category.symbol).frame(width: 24)
            .foregroundStyle(BlitzUI.secondaryText)
          VStack(alignment: .leading, spacing: 2) {
            Text(category.title).font(BlitzType.rowTitle)
            Text(category.detail).font(BlitzType.caption).foregroundStyle(BlitzUI.secondaryText)
              .lineLimit(1)
          }
          Spacer(minLength: 12)
          if items.isEmpty {
            Text("Checking…").font(BlitzType.caption).foregroundStyle(BlitzUI.tertiaryText)
          } else {
            BlitzTrailingValue(
              value: ByteText.full(items.reduce(0) { $0 + $1.bytes }), detail: count(selected))
          }
          Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold))
            .rotationEffect(.degrees(isExpanded ? 90 : 0))
            .foregroundStyle(BlitzUI.tertiaryText)
            .opacity(items.isEmpty ? 0 : 1)
        }.contentShape(Rectangle())
      }.buttonStyle(.plain).disabled(items.isEmpty).blitzPointingHand()
        .accessibilityLabel("\(isExpanded ? "Hide" : "Show") \(category.title)")
    }.blitzRow()
  }

  private func count(_ selected: [CleanItem]) -> String {
    let total = "\(items.count.formatted()) \(items.count == 1 ? "item" : "items")"
    if selected.isEmpty { return total }
    if selected.count == items.count { return "\(total) · all selected" }
    let size = ByteText.full(selected.reduce(0) { $0 + $1.bytes })
    return "\(selected.count.formatted()) of \(total) selected · \(size)"
  }
}

private struct CleanItemRow: View {
  let item: CleanItem
  @ObservedObject var model: CleanModel

  var body: some View {
    let reason = model.selection.reason(item)
    HStack(spacing: 12) {
      Toggle(
        isOn: Binding(
          get: { model.selection.contains(item) },
          set: { model.choose(.init(items: [item], isSelected: $0)) })
      ) { Text("Select \(item.name)") }
      .toggleStyle(BlitzCheckboxStyle(showsLabel: false))
      .disabled(reason != nil || model.isBusy)
      ApplicationIcon(
        source: .file(item.path), size: 24, fallback: item.isFolder ? "folder" : "doc")
      VStack(alignment: .leading, spacing: 2) {
        Text(item.name).font(BlitzType.body).lineLimit(1).truncationMode(.middle)
        Text(reason ?? item.note).font(BlitzType.caption)
          .foregroundStyle(reason == nil ? BlitzUI.secondaryText : BlitzUI.warning)
          .lineLimit(1).truncationMode(.middle)
      }.help(item.path)
      Spacer(minLength: 12)
      BlitzTrailingValue(value: ByteText.full(item.bytes), detail: Self.used(item.lastUsed))
      BlitzActionMenu(label: "More actions for \(item.name)") {
        Button("Show in Finder") { Finder.reveal(item.path) }
        Button("Copy path") { Pasteboard.copy(item.path) }
        Button("Keep always") { model.keep(item) }
      }
    }.blitzRow()
  }

  static func used(_ date: Date) -> String {
    let days = Int(Date.now.timeIntervalSince(date) / 86_400)
    switch days {
    case ..<1: return "Used today"
    case ..<60: return "Used \(days) \(days == 1 ? "day" : "days") ago"
    case ..<730: return "Used \(days / 30) months ago"
    default: return "Used \(days / 365) years ago"
    }
  }
}

private struct CleanActionBar: View {
  @ObservedObject var model: CleanModel
  let onReview: (RemovalGate.Method) -> Void

  var body: some View {
    VStack(spacing: 0) {
      Rectangle().fill(BlitzUI.separator).frame(height: 1)
      HStack(spacing: 12) {
        if let progress = model.progress { deleting(progress) } else { ready }
      }.padding(.horizontal, BlitzUI.pagePadding).frame(height: 72)
    }.background(BlitzUI.panelBackground)
  }

  @ViewBuilder private var ready: some View {
    let selection = model.selection
    let count = selection.paths.count
    VStack(alignment: .leading, spacing: 2) {
      Text(count == 0 ? "Nothing selected" : "\(ByteText.full(selection.bytes)) selected")
        .font(.system(size: 17, weight: .semibold)).monospacedDigit()
        .contentTransition(.numericText())
      Text(
        count == 0
          ? "Tick what should go." : "\(count.formatted()) \(count == 1 ? "item" : "items")"
      ).font(BlitzType.caption).foregroundStyle(BlitzUI.secondaryText)
    }
    Spacer(minLength: 12)
    Button("Move to Trash") { onReview(.trash) }.blitzButton(.secondary).controlSize(.large)
      .disabled(count == 0)
      .help("Keeps the files recoverable. Space comes back only when the Trash is emptied.")
    Button {
      onReview(.permanent)
    } label: {
      BlitzActionLabel(title: count == 0 ? "Delete" : "Delete \(ByteText.full(selection.bytes))")
    }.blitzButton(.accent).controlSize(.large).disabled(count == 0)
      .help("Deletes right away and gives the space back")
  }

  @ViewBuilder private func deleting(_ progress: CleanProgress) -> some View {
    CleanProgressLine(progress: progress)
    Button(model.isStopping ? "Stopping…" : "Stop") { model.stop() }.blitzButton(.secondary)
      .controlSize(.large).disabled(model.isStopping).frame(width: 110, alignment: .trailing)
  }
}

struct CleanProgressLine: View {
  let progress: CleanProgress

  var body: some View {
    let isLast = progress.done + 1 >= progress.total
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 8) {
        Text("Deleting \(progress.current)").font(BlitzType.rowTitle).lineLimit(1)
          .truncationMode(.middle)
        Spacer(minLength: 8)
        Text(
          "\((progress.done + 1).formatted()) of \(progress.total.formatted()) · \(ByteText.full(progress.deletedBytes)) done"
        ).font(BlitzType.numeric).foregroundStyle(BlitzUI.secondaryText)
      }
      BlitzProgressBar(
        fraction: isLast || progress.totalBytes == 0
          ? nil : Double(progress.deletedBytes) / Double(progress.totalBytes), height: 4)
    }
  }
}

private struct CleanReportCard: View {
  let report: CleanReport
  let onThinSnapshots: () -> Void
  let onUndo: () -> Void
  let onDismiss: () -> Void
  @State private var showsKept = false

  var body: some View {
    let kept = report.outcome.kept
    VStack(alignment: .leading, spacing: 12) {
      HStack(alignment: .top, spacing: 14) {
        BlitzIconTile(
          symbol: report.outcome.removed.isEmpty ? "exclamationmark" : "checkmark",
          tone: report.outcome.removed.isEmpty ? .warning : .good, size: 36)
        VStack(alignment: .leading, spacing: 4) {
          Text(report.isAutomatic ? "Cleaned automatically" : report.title)
            .font(.system(size: 17, weight: .semibold))
          Text(report.isAutomatic ? "\(report.title). \(report.detail)" : report.detail)
            .font(BlitzType.callout).foregroundStyle(BlitzUI.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
        }
        Spacer(minLength: 12)
        if report.isHeldBySnapshots {
          Button("Remove snapshots", action: onThinSnapshots).blitzButton(.secondary)
            .help("Asks macOS to thin local Time Machine snapshots")
        }
        if report.canUndo { Button("Undo", action: onUndo).blitzButton(.secondary) }
        Button("Done", action: onDismiss).blitzButton(.secondary)
      }
      if !kept.isEmpty {
        Button(
          "\(kept.count.formatted()) \(kept.count == 1 ? "item was" : "items were") kept · \(showsKept ? "Hide" : "See why")"
        ) { showsKept.toggle() }.buttonStyle(.plain).font(BlitzType.captionEmphasis)
          .foregroundStyle(BlitzUI.supportingText).blitzPointingHand().padding(.leading, 50)
        if showsKept {
          VStack(alignment: .leading, spacing: 6) {
            ForEach(kept.prefix(50)) { entry in
              HStack(spacing: 8) {
                Text(entry.item.name).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 8)
                Text(entry.reason).foregroundStyle(BlitzUI.secondaryText).lineLimit(1)
                  .truncationMode(.middle)
              }.font(BlitzType.caption).help(entry.item.path)
            }
          }.padding(.leading, 50)
        }
      }
    }.blitzCard(padding: 20)
  }
}

private struct CleanSwapCard: View {
  let bytes: UInt64
  let onMemory: () -> Void

  var body: some View {
    HStack(spacing: 14) {
      BlitzIconTile(symbol: "memorychip", tone: .warning, size: 32)
      VStack(alignment: .leading, spacing: 2) {
        Text("Open apps are using \(ByteText.full(bytes)) of this disk as memory")
          .font(BlitzType.rowTitle)
        Text("macOS gives it back after you quit heavy apps or restart.")
          .font(BlitzType.caption).foregroundStyle(BlitzUI.secondaryText)
      }
      Spacer(minLength: 12)
      Button("See apps", action: onMemory).blitzButton(.secondary)
    }.blitzCard(padding: 16)
  }
}

private struct CleanAutomaticCard: View {
  @AppStorage(CleanModel.automaticKey) private var isOn = false

  var body: some View {
    HStack(spacing: 14) {
      BlitzIconTile(symbol: "arrow.triangle.2.circlepath", tone: isOn ? .good : .muted, size: 32)
      VStack(alignment: .leading, spacing: 2) {
        Text("Clean automatically below \(DiskSpacePolicy.reserveLabel) free")
          .font(BlitzType.rowTitle)
        Text(
          "Deletes only temporary files, caches, old node_modules and build files that nothing uses. Your files are never touched."
        ).font(BlitzType.caption).foregroundStyle(BlitzUI.secondaryText)
          .fixedSize(horizontal: false, vertical: true)
      }
      Spacer(minLength: 12)
      Toggle("Clean automatically", isOn: $isOn).toggleStyle(BlitzSwitchStyle(showsLabel: false))
    }.blitzCard(padding: 16)
  }
}

struct CleanConfirmation: Equatable {
  let title: String
  let message: String
  let confirmTitle: String
  private static let limit = 200

  init(_ run: CleanRun) {
    let items = run.items
    let size = ByteText.full(items.reduce(0) { $0 + $1.bytes })
    let count = "\(items.count.formatted()) \(items.count == 1 ? "item" : "items")"
    let isPermanent = run.method == .permanent
    title = isPermanent ? "Delete \(count)?" : "Move \(count) to the Trash?"
    confirmTitle = isPermanent ? "Delete \(size)" : "Move to Trash"
    let personal = items.filter { $0.category.isPersonal }
    var lines = personal.prefix(Self.limit).map { "\($0.name) · \(ByteText.full($0.bytes))" }
    let rest = personal.dropFirst(Self.limit)
    if !rest.isEmpty {
      lines.append(
        "\(rest.count.formatted()) more of your files · \(ByteText.full(rest.reduce(0) { $0 + $1.bytes }))"
      )
    }
    for category in CleanCategory.safe {
      let group = items.filter { $0.category == category }
      guard !group.isEmpty else { continue }
      lines.append(
        "\(category.title) (\(group.count.formatted())) · \(ByteText.full(group.reduce(0) { $0 + $1.bytes }))"
      )
    }
    var note =
      isPermanent
      ? "Deleted right away, not moved to the Trash. This can't be undone."
      : "You can put them back from the Trash. Space comes back only when the Trash is emptied."
    if personal.contains(where: { $0.note.contains("iCloud") }) {
      note += " Files in iCloud Drive disappear from your other devices too."
    }
    if !isPermanent, items.contains(where: { $0.category == .trash }) {
      note += " Items already in the Trash are deleted."
    }
    message =
      lines.joined(separator: "\n") + "\n\n" + note
      + " Anything in use or changed since the check is kept."
  }
}
