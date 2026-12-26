# Design rules

The rules BlitzClean follows today. When a user request changes one, edit the rule here and add a dated entry
explaining why to [DESIGN-HISTORY.md](DESIGN-HISTORY.md). Never leave two rules that disagree.

## Principles

- Say what is wrong and offer the one action that fixes it. Numbers support a decision; they are not the page.
- Promise only what an action will do. Show what it actually did, measured afterwards.
- Calm by default: neutral ink, one mint accent, amber and red only for state that needs attention.
- Define each feature once. Other places link to its owner; they never re-render its list or controls.
- No layout shifts: rescans keep the last result on screen and swap in once; rows keep their order; spinners
  have a reserved slot; controls that change state keep a fixed width.

## Tokens

- Surfaces: one dark canvas (`BlitzUI.canvasBackground`); every card, table and panel uses `blitzSurface()`
  (panel fill, hairline border, 12-point corners). `blitzCard(padding:)` adds padding. Nothing else draws a card.
- Text: `BlitzType` sizes; `BlitzUI.primaryText`, `supportingText`, `secondaryText`, `tertiaryText` tiers.
  Large figures use `BlitzNumberFont` (rounded). Values align trailing with monospaced digits.
- Status: `BlitzStatusTone` is the only status type (`good`, `working`, `warning`, `critical`, `muted`).
  `MemoryRisk.tone` maps memory risk to it; rising memory stays gray.
- Color: `BlitzUI.mint` marks the recommended action and finished fixes; `BlitzUI.warning` and
  `BlitzUI.recordRed` mark warning and critical state. Readings draw in `BlitzStatusTone.meterColor`: mint
  while fine, neutral ink for plain amounts (row meters), amber or red at warning or critical. The drive bar
  is the one categorical chart (`DriveGroup.color`, muted hues of equal lightness, gray for Trash and system).
- Icons: `BlitzIconTile(symbol:tone:size:)` is the only icon square: a soft top-lit gradient and hierarchical
  glyph, neutral by default, tinted with a faint glow at warning or critical, mint for good. Real app icons (`ApplicationIcon`) and project logos (`ProjectIcon`) are
  used where they exist; the sidebar uses plain outline glyphs that fill when selected.

## Components

- Pages: `BlitzPageHeader` with at most two actions. Group labels: `BlitzGroupLabel` or `BlitzSectionHeader`
  with a count.
- Lists: rows (`blitzRow`) inside one `blitzTable`, divided by `BlitzRowDivider`. A row has one primary action
  and, when needed, `BlitzActionMenu` for the rest. Long lists cap and offer `BlitzShowAllButton`.
- Buttons: `BlitzButtonStyle` via `.blitzButton(.accent | .emphasized | .secondary | .quiet)`. One mint
  (`.accent`) button per view at most, on the recommended fix. Labels name the action with its glyph through
  `BlitzActionLabel` (Delete, Stop, Pause, Revive…), never "OK" or "Do it". A running action keeps its label
  and shows progress beside it.
- Controls: `BlitzSegmentedPicker` for choices (no dropdowns in settings or storage), `BlitzSwitchStyle`,
  `BlitzCheckboxStyle`, `BlitzSearchField`. Menus draw inside the window through `blitzDropdownHost`.
- Status: `BlitzStatusDot`, `BlitzStatusBadge`, `BlitzStatusLine`. Badges report exceptions only (Paused,
  Not responding, Detached); normal states get none. Empty states are one line of text.
- Data: `BlitzRingGauge` for a share of a whole (sweeps in, eases on change), `BlitzMeter` for capsule meters
  (sidebar, rows), `BlitzSparkline` for a short trend, `ResourcePlot` for history (percent gridlines,
  latest-value dot, hover readout on page charts), `SegmentedBar` for composition, `BlitzProgressBar` for long
  work (a filling bar when the share is known, a moving sheen when not; no bare spinner for a scan). Changing
  numbers use `.contentTransition(.numericText())`. Page switches cross-fade in 0.16 s.
- Confirmation: `BlitzConfirmation` for irreversible or bulk actions: a floating card (max 560 points wide,
  14-point corners, shadow) at the bottom of the page with the action's icon in red, the items as a table of
  name and size, one note on what stays, Cancel and a solid red confirm button (`.destructive`). Callers write
  "name · size" lines, a blank line, then the note. Single Quit, Stop and Pause run immediately.

## Pages

- **Sidebar**: Overview, Memory, CPU, Storage, Revive apps, Projects (⌘1–⌘6), Settings. Each item has one gray
  caption (free disk, free RAM and its top app…) and a status dot at warning or critical. Memory, CPU and
  Storage add a 3-point meter of how full they are.
- **Overview**: a row of three vitals (Memory, CPU, Disk: ring gauge with the percentage, one caption, a
  15-minute sparkline or a meter), each opening its page. Problems follow, one card each, worst first
  (`OverviewProblems.order`), then Connected drives with the same capacity readings and per-drive actions as
  Storage: Clean, Browse folders, Largest files. A card states the problem,
  one sentence on why it matters and what the button does, one large button with the amount ("Free up to
  10 GB", "Close idle · 9 GB", "See agents", "Pause", "Revive"), a quiet line naming what it touches and a few
  quiet links for things that need a look first. Free deletes what Storage → Clean marks safe on the startup
  disk, after one confirmation, and its amount comes from that same check; personal files are never part of it.
  Old iOS simulators and the size of your own files are links to Storage. While deleting,
  the button becomes a progress bar with the current item, the space freed so far and the free space now. When
  nothing is wrong one card says so. A restart caused by memory running out gets a card naming what held
  the memory (from the kernel panic report) with Got It, and a build paused too long gets Stop · size. The deep checkup is a quiet link until it runs.
- **Memory / CPU**: a verdict card (a ring gauge of the share in use, state, the numbers that explain it, one
  recommended fix; Memory then shows apps, compressed and free as one bar with what moved to disk; both end
  with the history chart) above one ranked list of things a person recognizes (an AI session, an app with its
  helpers, `node · project`). Each row's value has a meter: share of RAM, or share of the busiest row for CPU.
  CPU tone follows `MenuBarTones.cpu` everywhere (warning from 75%); disk tone follows the 30 GB reserve
  (`DiskSpacePolicy`) everywhere, Overview's disk card included. Memory rows
  Stop or Quit; CPU rows Pause. Menus hold Run in background, Force Quit (confirmed) and Show in Finder.
  Above the list, Paused to protect memory shows builds the brake paused, each with Resume, or Stop once
  memory has stayed short for two minutes (Stop is the only action that frees a paused build's memory).
  Memory ends with Background load: login services that hold memory or keep failing (Turn Off, confirmed;
  the plist moves to `LaunchAgents/Disabled by BlitzClean`), virtual machines, tool servers every agent
  session starts again, memory cleaner apps (Quit) and apps macOS flagged for 30 GB+ of disk writes.
- Overview’s header opens Storage → Clean.
- **Storage → Clean** is the first tab and the one place to delete. Drive chips pick this Mac or a connected
  writable drive. "Safe to delete" is selected in advance: temporary files, downloaded installers, zips already
  unpacked, duplicate downloads, caches, node_modules unused for 30 days, project build files, Trash. On an
  external drive node_modules and build files are listed but never selected in advance. A project folder that
  cannot be reinstalled or is in use stays listed with the reason. "Your files" never is: downloads, videos,
  zips and disk images, other large files, each found on every drive, with one click to select what was unused
  for 30 days, 3 months or 6 months. Rows open to their files, largest first, with last use and Keep always.
  A partly selected row shows a minus and a click clears it.
  Sizes are what deleting gives back: a clone or hard link that shares its data counts as nothing.
- The bar at the bottom holds the selected size, Move to Trash and Delete (accent). The confirmation names each
  personal file and groups the rest. The result states the measured free space before and after, why items were
  kept and which app holds them, and offers Undo after a move to the Trash. When Time Machine snapshots still
  hold the space it says so and offers to thin them.
- When apps have written 5 GB or more of memory to disk, Clean says so first and links to Memory.
- Clean automatically (off until the user turns it on) runs when less than 30 GB is free, at most every 30
  minutes, on temporary files, caches, old node_modules and build files only, and sends a notification with the
  result.
- Mole tools closes the page: one row per Mole feature with a quiet Preview (dry run) and Choose or Run…. They
  open in Terminal. Tools that start without showing a list (Run…) ask first. Version and Update sit in the
  header. The card is hidden when Mole is not installed.
- **Storage → Drives** lists connected volumes with free and total space, Browse folders and Largest files.
  Each drive has a capacity ring with its percent used in the center and labeled used and free amounts.
  Periwinkle marks used space and mint marks free space in Overview, Storage and the compact tray charts.
  Select a ring to see measured categories, then select a bar for the largest files and media thumbnails.
  What grew compares top-level folders between completed scans of that volume. Review cleanup compares file
  contents, identifies build folders and lets people protect a folder with Keep always.
  Additional mounted volumes expand on demand. The startup disk breakdown follows the list.
  Browse offers folder and file review with Move to Trash or Delete permanently. Developer holds simulators,
  Docker, worktrees, diagnostic reports and the removal log.
  Data an owning app
  manages is shown with where to remove it. iOS downloads macOS protects are named, not offered.
- **Revive apps**: regular apps plus any app that is paused or not responding; never a BlitzClean copy. Hangs
  come from the WindowServer flag (`WindowServerHangProbe`), with the Accessibility probe as a second signal.
  Monitoring continues with the dashboard closed. Revive keeps the current window in front.
  Each row has Revive; Force Quit appears only on rows with a problem.
- **Projects**: an agent card (sessions per tool, memory held, room for more; no room while memory is at warning
  or worse), then Active ports, then Repositories (one card per Git repository, one row per active worktree with branch, changes,
  agents, programs, ports, memory, Stop and agent Pause/Quit; idle worktrees folded), Other running folders,
  Leftover processes and Saved projects.
  Active ports lists every listening port with its owner, folder, uptime and memory. The port number opens it.
  Stop acts at once on a server the user started and asks first for services, apps and helpers an app started.
  "Stop N…" covers only those servers. Apps and macOS are folded. Opening the page always reads ports again.
- **Tray**: header naming the worst state in a few words ("All good", "Memory is short", "1 app not
  responding"), three ring gauges (Memory, CPU, Storage) that open their pages, one card holding the problem
  and the one fix it can run (absent when nothing is wrong), the three largest memory users with meters, and a
  footer of Emergency controls, Revive apps only while an app needs it, and Open BlitzClean.
  Connected drives below the gauges expands on demand and remembers the choice. Its actions match Storage.
- **Menu bar**: the full-color app icon, as BlitzRecorder shows it, then the chosen readings. A dot on the
  icon is amber or red while memory is at risk and mint while an update is ready. The dev build shows only its
  icon and DEV while the released app runs.
- **Updates**: Sparkle checks quietly at every launch and once a day, and installs on quit. A found update
  shows as the menu bar dot and the tray's Update button; it never opens a window by itself.

## Safety

- Every removal passes `RemovalGate`; every signal re-checks the process identity. Failure to read state means
  do nothing and say why.
- One confirmation covers a deletion. It names every personal file, and Move to Trash with Undo sits beside Delete.
- Nothing personal is selected until the user picks it. Files in Git repositories and editing libraries are never
  picked by age, only one by one.
- Each item is checked again right before it goes: same file, unchanged, not open, not named in a running command.
- Permissions are requested only from Settings → Finish setup.

## Verification

Inspect changed screens in the installed app (`./script/build_and_run.sh`), at compact and standard sizes, with
loading, empty, long-name and busy states. `BLITZCLEAN_DESIGN_DIR=<dir> swift test --filter DesignRenderTests`
writes offscreen screenshots. A successful build is not visual acceptance.
