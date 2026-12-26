# BlitzClean features

This is the detailed reference for each part of BlitzClean.
The [README](../README.md) has the overview, and [Privacy](PRIVACY.md) covers data and permissions.

## Pages

| Page | What it does |
| --- | --- |
| Overview | One-click cache cleanup, CPU, RAM, storage, pressure guidance, and the AI threads using the most memory. |
| Memory | Apps and AI sessions with process controls, individual process footprints, search, and pressure history. |
| CPU | Current usage per process. A process using several cores can exceed 100%. |
| Storage | Clean (delete on any drive), Drives, Browse, and Developer, with no nested tab bar. |
| Revive apps | Live app checks, Revive and Force Quit on each app, bulk recovery for stopped apps, and recent crashes. |
| Projects | Active ports with Stop. Servers and background workers grouped by project, with memory, CPU, Stop, Pause and Resume, and Keep running. Leftover processes whose app or terminal closed. |
| Settings | Permission setup, menu bar values, notifications, launch at login, and project locations. |

## Menu bar

The menu bar shows CPU, RAM, and free storage. Clicking it opens a panel with a memory chart, CPU and storage
tiles, the apps using the most memory, and shortcuts into the dashboard.

Resource samples update every two seconds. Project, disk, and window checks run on their own, slower schedules.
Process and AI-session snapshots also refresh every two seconds while BlitzClean is in front, and never overlap.
In the background, process checks slow to about every eight to ten seconds.

Closing the dashboard with its red button, Command-W, Command-Q, or Dock Quit keeps the menu bar monitor running.
To exit completely, open the panel's gear menu and choose Stop monitoring and quit.

Settings offers Available GB, Used GB, and Used % for RAM, and remembers the choice.
Available memory includes memory macOS can reclaim for apps. CPU is always a utilization percentage.

## Permissions

Settings > Finish setup lists the permissions that are still missing, and disappears once all are granted.

- Notifications, for memory and disk warnings.
- Accessibility, to detect frozen app windows. Without it, BlitzClean still reads process state.
- Full Disk Access, to measure protected folders such as Mail and Safari data.

## Recover apps

Open Revive apps from the sidebar, the menu bar, or the Tools menu (`Shift-Command-R`).
Stopped and unresponsive apps are listed first, and each Revive runs without waiting for the full scan.

Revive resumes stopped processes and checks whether their windows respond. It does not restart a running app.
An app stuck in a deadlock can stay unresponsive; Force Quit is then available, after an inline warning about
unsaved work.

Recent crashes can be reopened or dismissed. A successful recovery never hides a later stopped state.

## Memory by process

Memory → Processes shows individual physical footprints from the existing live process snapshot.
Each row has a process label, owning app when identifiable, PID, and RAM usage without child-process totals.
Search matches names, owners, PIDs, and project paths. Rows are sorted by RAM, then PID, with unavailable
measurements last. The first 30 rows appear initially; Show all reveals the remainder.
The list covers accessible processes in the current user account and excludes BlitzClean itself.
These footprints do not sum to total system RAM. The existing Apps & AI view retains process controls.

## Active ports

Projects lists every port something on this Mac is listening on (`lsof`), read again each time the page opens.
Each row shows the port, what holds it, its folder, PID, uptime and RAM. Click the port to open it in the browser.
A badge marks ports other devices on your network can reach. The search field accepts a port number.

- **Servers you started** stop at once with SIGTERM. **Stop N…** stops them together after you confirm the list.
- **Helpers an app started** (its parent process is that app) and **background services** ask first. A service is
  stopped with `launchctl bootout` and stays off until you log in again or start it yourself.
- **Apps** quit normally and can still ask you to save. **macOS** ports cannot be stopped here; the AirPlay
  Receiver row (5000 and 7000) opens its setting.

Before each stop, BlitzClean checks that the PID still has the same start time and executable. Projects set to Keep
running are left alone. A process still running after four seconds gets Force Quit. When something else opens the
port again, the message names it.

## Leftover processes

Projects lists processes that kept running after the app or terminal that started them closed:
a dev server from a closed terminal tab, a Gradle daemon, or a helper of an app that quit.
Each row shows what it runs (`python http.server`, `java GradleDaemon`), its folder, PID, uptime, RAM, and CPU.

A leftover is a process you own whose parent is launchd and that launchd does not manage. BlitzClean skips
launchd jobs (`launchctl list`, which includes Homebrew services), apps, app extensions, XPC services, macOS
components, and helpers of apps that are still running. AI sessions stay in Memory, where detached ones are
marked. Processes in a Keep running project are not listed. If the launchd job list cannot be read, no
leftovers are shown. `ssh-agent`, `gpg-agent`, `keyboxd`, and `dirmngr` are always skipped.

Quit sends SIGTERM to one process at once. Quit all and Force Quit (SIGKILL) ask first. Before each signal,
BlitzClean checks again that the PID has the same start time and executable, that you own it, that launchd is
still its parent, and that it is not in a Keep running project. Quit never turns into Force Quit; a process that
is still running after three seconds gets a message that points to Force Quit. Hide removes an executable name
from the list until Show again. Hidden names are the only saved data.

## Find and remove storage

### Clean

Storage opens on Clean. Pick this Mac or a connected drive; BlitzClean checks it and lists what can go.

- **Safe to delete**, selected in advance: temporary files, installers of apps you already have, zips whose
  contents are already unpacked, duplicate downloads, caches, `node_modules`, build output, the Trash.
- **node_modules** is selected in advance only when its project was not used for 30 days, and never on an external
  drive. Folders without a lockfile or `package.json`, in use, or shared with another folder are listed with the
  reason and kept. Mounted disk images are not searched.
- **Your files**, never selected in advance: Downloads and Desktop, videos, zips and disk images, and other files
  over 50 MB. Select everything unused for 30 days, 3 months or 6 months in one click, or tick files one by one.
- **Delete** frees the space right away and cannot be undone. **Move to Trash** keeps files recoverable, with Undo;
  that space returns when the Trash is emptied.
- Files that are open, named in a running command, or changed since the check are kept, with the app that holds
  them. Files in Git repositories and editing libraries are left out of the age picks.
- Sizes count only what deleting gives back. Copies that share their data on disk are left out.
- The result shows the free space measured before and after.
- **Clean automatically below 30 GB free** is off until you turn it on. It deletes only temporary files, caches
  old `node_modules` and build files, at most every 30 minutes, and notifies you.
- When open apps have written 5 GB or more of memory to the disk, Clean shows the amount and opens Memory.

Emptying the Trash from BlitzClean needs Full Disk Access.

### Mole tools

The end of Clean runs [Mole](https://mole.fit), a separate command-line cleaner, in Terminal: Slim apps
(`mo slim`), Remove apps (`mo uninstall`), Old project files (`mo purge`), Deep clean (`mo clean`) and Refresh macOS
(`mo optimize`). Preview adds `--dry-run` and changes nothing. Deep clean and Refresh macOS start without a list, so
they ask first. Update runs `mo update`. The card shows only when Mole is installed (`brew install mole`). What Mole
removes is not in BlitzClean's removal log.

### Quick clean

Overview scans known npm, Homebrew, pip, Yarn, Xcode, Safari, Chrome, and Firefox cache locations on first appearance.
Clean permanently removes all eligible caches with one click. Candidates must be unchanged for at least
seven days; running tools, open files, symbolic links, changed contents, and unverifiable checks block removal.
This does not remove apps, personal files, project dependencies, or Docker data.
The animation runs during scanning and cleanup and respects Reduce Motion. Completion reports removed cache
bytes separately from the observed change in free disk space. Skips remain visible through Details, which opens
Storage → Developer. Scan again refreshes the estimate. No Mole installation is required.

### System Data cleanup

Storage → Developer starts with System Data cleanup. It lists eligible caches and user-owned diagnostic reports.
Browser caches stay while the browser or known helpers run. Personal browser profiles, history, and passwords
are outside the supported cache roots. Cache contents must be unchanged for at least seven days.
Diagnostic reports must be regular `.ips`, `.crash`, `.diag`, `.hang`, or `.spin` files, directly inside the
current user's `~/Library/Logs/DiagnosticReports`, and unchanged for at least 30 days. Reports are excluded
from Overview's one-click Clean action; deletion requires explicit selection and inline review.
All removals recheck location, identity, age, current ownership, and open files, and use the shared history.

The eligible cleanup size is not Apple's full System Data figure. As described in
[Apple's Storage documentation](https://support.apple.com/en-lamr/guide/mac-help/mchl3d437fbc/mac), that category
also contains runtime resources and app support data. BlitzClean does not delete macOS, swap, backups,
or app databases through this feature.

### Browse

Move through drives and folders in the same window, and select files or folders to move to the Trash.

### Largest files

Scan every connected local drive, including hidden files, app packages, and dependency folders.
BlitzClean keeps the 5,000 largest files, shows progress, can be cancelled, and lists locations it could not read.
It remembers whether you last used Browse or Largest files.

### Inventory

See installed apps, vendor app folders, Xcode, simulator data, caches, and developer storage.

### Cleanup

Review caches, dependencies, build output, simulators, Docker, worktrees, and folders removed before.

### Simulated devices

Shut down an iPhone simulator, then delete that device's apps and data after an inline review.
BlitzClean uses Apple's simulator service, checks that the device is gone, and records the removal.
Installed iOS runtimes stay.

### Remove again

See when rebuildable folders grow back. Activity and file checks run again before each removal.

### Measuring folders

Listing a folder is separate from measuring it, so navigation never waits for sizes.
Sizes and comparison bars stay visible when you come back to a folder and while it refreshes.
The last 60 folder listings survive a relaunch, including measurements that were interrupted.
Largest files has no depth limit or time cutoff, and folders it cannot read stay marked as incomplete.

## Review media

- Filter videos, images, and other file types by age, size, and path, and sort by size or date.
- Find exact duplicates by comparing SHA-256 hashes as files stream in. Hard links are skipped, and one copy
  per group is always kept.
- With FFmpeg installed, make smaller SDR MP4 or JPEG copies, lossless PNGs, or join compatible clips.
  Originals are kept, free space is checked first, and every output is fully decoded to verify it.

FFmpeg is optional and never downloaded automatically.
BlitzClean refuses HDR video, animated images, transparent images converted to JPEG, and joins of clips
with incompatible streams.

## History and pressure

CPU and RAM charts keep two-second detail for 15 minutes and five-minute points for seven days.
Each sample records the app using the most CPU and the most RAM; CPU and Memory list the biggest users for the
selected range. Older points keep each five-minute peak and its cause. The chart file is limited to 1 MiB. Scan results, filters, export history, and the removal log are also saved locally.

Pressure warnings look at memory pressure, compression, swap, the disk reserve, and CPU.
Projects can opt in to automatic pausing. Pausing stops CPU work but keeps the memory allocated,
and BlitzClean never kills apps or deletes files on its own.

## Removal and process rules

Storage → Clean deletes or moves to the Trash what you selected, after a confirmation that names each of your files.
Every item gets a fresh identity check first. Items in the Trash stay recoverable until the Trash is emptied.

Overview's Clean action permanently deletes the eligible known caches shown in its estimate.
Storage's cache and developer cleanup permanently delete rebuildable data after individual selection and review.
Old diagnostic reports are also permanently removable after individual selection and review; they cannot be recovered.
Running tools, open files, recent changes, protected paths, or an incomplete check block the removal.
Scans select only items marked safe to delete, never your own files.

A folder's size is an estimate of the space you get back. APFS shared blocks and files written in the
meantime change the real result.

Quit and Stop on a single item, including a leftover process, run immediately and keep the app's own save dialogs.
Force Quit and bulk actions ask for confirmation first. Stop never turns into Force Quit on its own.

Memory offers Stop for local AI workers, with Suspend/Resume in the action menu.
Suspension stops local workers and keeps their RAM; generation running on a remote server can continue.
Each row shows the verified session name when there is one, plus the provider, project, process ID,
and any tools it started. Claude running Codex appears as Claude Code that includes Codex CLI,
and cmux appears as the terminal host. Shared desktop workers can't always be matched to a chat title,
so they are labeled as worker groups.

Automatic pausing skips projects marked Keep running and never touches AI or tool sessions.
BlitzClean uses no memory purge commands and no artificial memory pressure.

### Conservative cleanup boundaries

Docker inspection and cleanup require a local Unix socket; SSH and TCP contexts are rejected.
Each operation pins its endpoint so a context switch cannot redirect its commands. Image pruning
preserves tagged images and removes only dangling images; build-cache pruning remains available.
Docker's displayed reclaimable estimate can therefore exceed the amount this conservative cleanup removes.
The cleanup action counts only eligible dangling images and build cache; unknown image eligibility is excluded.

Emergency controls open with Control–Option–Command–R or from the tray and Tools menu.
They run in a separate process and read native process identities without waiting for dashboard scans.
Stop requests graceful shutdown; Force Stop asks inline and can lose unsaved work.
The shared Codex app target affects all chats and requires confirmation even for suspension or normal Stop.
Stopping local workers does not cancel remote generation, and restarting a service does not restore its heap.
The panel cannot guarantee responsiveness during an OS-wide kernel or storage stall.

Projects associates Docker containers through Compose/Supabase labels and explicit manual assignments.
Unassigned containers stay visible separately. Stop/Start preserves containers and database volumes.
Each container gets 120 seconds to shut down, so databases can flush, before Docker forces it to stop.
Project Stop includes native compilers and runtime descendants, then checks for remaining or restarted workers.

Repeat folder removal honors Keep running and refuses recent files (seven days), tracked files,
open files, symbolic links, incomplete checks, and trees that change during validation.
This can keep dependency folders containing symlinks; review those with their package manager instead.

Automatic HTTP probes use literal loopback addresses only. External redirects and external favicon
URLs are rejected, and probes do not use configured HTTP proxies. IPv4 and IPv6 loopback servers are supported.

Known warnings about inaccessible Time Machine snapshot mounts stay separate from open-file records.
Other activity-check errors and incomplete warning messages still block removal.
