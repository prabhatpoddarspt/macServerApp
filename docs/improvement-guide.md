# OpsDeck improvement guide

Tested on 16 Nov 2026 against the running `ServerCTL.app` (window title OpsDeck, version 1.2.0).

The first fix pass is in the tree:

- PM2 crash-loop banner only flags processes that are errored or restarting, not ones with a high lifetime restart count.
- Recent activity is stored per server and cleared from the dashboard when you disconnect.
- Health shows a dash until a real sample arrives, including connection count. The old 12.4 / 44.2 / 61.8 / 24 placeholders are gone.
- Dashboard polling defaults to 5 seconds and pauses while OpsDeck is in the background.
- The file browser follows directory symlinks such as `/bin` and shows the link target.
- Ports and PIDs are drawn without thousands separators.
- Removing a saved server asks first, and the remove control is a normal hit target.
- Projects shows a loading dash instead of zeros while the directory scan is in flight.

Fleet view, alerts, deploy history, and the other feature ideas below are still open.

The pass connected to the saved **butru** dev server with the stored sudo session, opened every sidebar screen, and only read what was on screen. Nothing was cleaned, restarted, deleted, deployed, or upgraded. The session was disconnected afterward so the one-second refresh would not keep running as root.

Settings tabs that can change the machine (package upgrades, user management, cron edits, server setup installs, firewall changes) were reviewed in code and left unclicked.

## What already works

| Screen | What the live session showed |
|---|---|
| Connect | Saved servers, environment colors, sudo and key auth, connect from a saved row |
| Dashboard | Real CPU, RAM, disk, load, OS, kernel, virtualization, top processes, projects |
| Files | Root listing as root: names, age, and permission bits |
| Projects | After load: 3 projects, 5 items, 4 running apps, RAM and disk totals |
| PM2 | 4 processes, all online, CPU, RAM, storage, lifetime restarts |
| Benchmark | Live Morgan-log listener, idle until new request lines arrive |
| Docker | 2 containers, 1 running (MongoDB), 1 stopped, CPU and RAM |
| MongoDB | Connected to the running Mongo container and showed databases |
| Nginx | Installed, running, 1.24.0, 3 workers, config test OK, 4 sites |
| Sessions | Current SSH session, user, login time, failed-login count |
| SSH Tunnels | MongoDB and Redis one-click presets, stopped, with a correct connection URI |
| Settings | Live session card, projects root, backup, disconnect, version 1.2.0 |

Valkey / Redis stayed out of the sidebar because no Valkey or Redis container was running. That hide-when-absent behavior is right.

The terminal page opened. Its shell is a custom text view, so it exposes no text to accessibility and the prompt could not be read from outside the app.

## Fix these first

These showed up on the live server or in the code path that screen uses.

### 1. PM2 “crash loop” is a false alarm

On butru every process was **online (4/4)** and the page still said **4 processes errored or in crash loop**, naming `BUTRU_BACKEND`, `BUTRU_WEB`, `dev_website`, and `dev_server`. Lifetime restarts were 2146.

`PM2Process.isRestartingLoop` treats any process with `restarts >= 5` as crashing, including a healthy online process. After a few weeks every real app trips that banner, so the warning stops meaning anything.

Count restarts in a recent window (for example the last 10 minutes), or compare status `errored` / `restarting` only. Show lifetime restarts as a column, which the table already does, and keep the banner for processes that are actually down or flapping.

### 2. Recent activity mixes servers

On the butru dashboard, Recent Activity included deploy failures for `vendor-barcode` and `Vendor-QR-FE` run by another server user, plus “SSH connected” for butru. `AppState.activity` is one in-memory list. `disconnect()` does not clear it, and entries have no server id.

Tag every entry with server id and name. Show only the connected server. Clear or swap the list when the session changes. Persist it per server if the history is worth keeping after quit.

### 3. Health numbers are invented when there is no sample

`HealthView` falls back to hardcoded values when `healthHistory` is empty:

- CPU `12.4%`
- RAM `44.2%`
- Disk `61.8%`
- Active connections `"24"` (this one is always the string 24, even when history exists)

Show an em dash or “Waiting for sample” until a real point arrives. Drive connections from `ServerHealth.connections`.

### 4. The app’s own refresh is the heaviest process

Default refresh is 1 second. On butru the top CPU process was `sudo` at about 66% while the dashboard was open. Root is on for this saved server, and each tick re-reads health, processes, PM2, Docker, and projects over SSH.

- Default to 5 seconds. Keep 1 second as an explicit “Live” choice.
- Pause the timer when the window is hidden or the Mac is asleep.
- Read metrics with the login user. Use sudo only for actions that need it.
- Split the tick: health every few seconds, projects and Docker every 15–30 seconds.

### 5. Destructive actions sit on the home screen

The dashboard opens with Clean Temp, Clean RAM (`drop_caches`), Clean Swap, Clean CPU, and Deep Clean All. Kill is on the process rows. There is no extra confirmation when the server color is Prod.

Move cleaning into Settings → Storage. For Prod (and any red server), require typing the server name before clean, kill, delete, prune, reload, or user removal. Dev can keep a single confirm.

### 6. Projects paints zeros, then the real numbers

The first read of Projects was `TOTAL PROJECTS 0` and `0 items`. A few seconds later the same page showed 3 projects and 4 running apps. The empty state and the loading state are the same widgets.

Keep the previous numbers, or show a spinner in the stat tiles until `browseProjects` returns. The dashboard and the Projects page should share one cache so “Manage all” does not flash an empty server.

### 7. File browser treats symlinks as files

Listing uses `os.lstat` and `S_ISDIR`, so `/bin` and `/lib` (symlinks on Ubuntu’s merged `/usr`) are not folders and cannot be opened. Accessibility also exposed those rows as `bin.usr-is-merged` and `lib.usr-is-merged`.

Follow directory symlinks when deciding `dir`. Show the link target in its own column. Keep the real name (`bin`, `lib`) as the label.

### 8. Ports and PIDs pick up thousands separators

With this Mac’s locale, accessibility read tunnel ports as `127.0.0.1:27,017` and `127.0.0.1:6,379`, and a dashboard PID as `36,85,658`. The Mongo URI on the same card was the correct `27017`. VoiceOver and copy-from-label will get the wrong port.

Format ports, PIDs, and counts with a fixed `en_US_POSIX` number style, or `Text(verbatim:)`, so grouping never lands on an identifier.

### 9. Connect screen is easy to mis-tap

On the signed-out window:

- A previous failure, “SSH session dropped”, was still on the form.
- Remove is a 7×7 control beside Connect.
- Host lines are clipped to about 117 points, so the address and key name are cut off.
- Prod and Dev rows use the same connect action.

Clear `connectError` when the form changes. Make Remove a real button with a confirm. Let the subtitle use the full row width. Ask for a confirm when the chosen color is Prod.

## How to improve the codebase

The app is one executable target, about 54,000 lines, and it has no test target. A few files carry most of the product:

| File | Lines | What it holds |
|---|---|---|
| `SSH/RemoteOps.swift` | 7,122 | Almost every remote command |
| `Views/MongoView.swift` | 4,033 | Mongo browser |
| `Views/ProcessViews.swift` | 3,359 | PM2 and Docker |
| `Views/SettingsView.swift` | 2,478 | 13 different products in one view |
| `AppState.swift` | 2,244 | Session, pages, and feature state |

`README.md` still describes an early dashboard (health, PM2, Docker, Nginx, projects, shell). The shipping app also has Files, Benchmark, Mongo, Valkey, Sessions, Tunnels, and a settings area with backup, setup, security, health, task manager, cron, users, packages, GitHub, and Gemini. The binary and bundle say ServerCTL. The sidebar and about card say OpsDeck.

Do this in order:

1. Pick one product name and use it in the bundle name, window title, about card, and README.
2. Add a test target. Start with pure parsers: PM2 JSON, Docker rows, nginx site lists, file listings, benchmark log lines, tunnel port text. Those fail in the UI exactly as they did above, and they do not need a live server.
3. Split `RemoteOps` by feature (health, files, projects, pm2, docker, nginx, mongo) so a change to cron cannot break file listing.
4. Split `SettingsView` along the tabs that already exist. Security, Health, Setup, and Task Manager are already separate types. General, cron, users, storage, packages, GitHub, and Gemini should be too.
5. Rewrite the README from `Page` and `SettingsTab` so a new teammate can see the real surface.

## New features worth adding

Ordered for a team that already keeps many named Prod and Dev servers in this app.

### Fleet home

A screen before connect that shows every saved server: last seen, color, whether the last SSH session is still healthy, disk, and “PM2 down” if known. Today you learn a server is sick only after connecting to it. A lightweight parallel probe (one SSH command, no sudo, no 1-second loop) is enough.

### Real alerts

Health rules and uptime checks exist, and they only work while the window is open. Add a small background check for the servers you mark as watched:

- disk over a threshold
- PM2 status `errored` or restarting now (not lifetime restarts)
- nginx config test failed
- TLS certificate inside 14 days
- failed SSH bursts from the Sessions data you already collect

Deliver to a webhook (Slack or Telegram). Local notifications already exist in `NotificationManager` and can stay as the fallback.

### Deploy history on the project

Activity already records “Deploy failed” and “Deploy finished”, then throws the line away on the next server. Store the last deploys per project: who, branch, commit, exit code, and a link to that job’s log. Add rollback as “restart the previous release folder” only where the project already has a release path. Do not invent a second deploy system beside PM2 and Docker.

### Command palette

`⌘K` to jump to a page, a project, a PM2 process, a nginx site, or a tunnel. The sidebar is 12 items and Settings hides another 13. A palette removes the hunting without a new information architecture.

### Postgres, the same way Mongo works

Mongo and Valkey appear when their containers are running. MySQL and Postgres show up in Docker as “utilities” and then have no browser. A read-only schema and table browser, plus a tunnel preset like the Mongo one, matches how this app is already used.

### Safe nginx edit

The nginx page can edit, test, and reload. Add a diff against the file on disk before save, and refuse reload when `nginx -t` fails. You already run the test. Put the result in the save path so a bad edit cannot become the running config.

### App lock

Saved servers, key paths, and “Clear Saved Passwords” are one click away on the connect screen. Gate the saved-server list with Touch ID or the Mac password after sleep or after a few minutes idle. Backup already copies Keychain credentials and Gemini keys to Google Drive. Say that in the backup button itself, and require Touch ID before upload.

### Per-server notes and owners

Each saved server needs a one-line note (“barcode API, do not prune”) and an owner. The color tag is doing that job today and it is not enough once two people share a laptop full of Prod rows.

### Log hub

PM2 logs, nginx access and error logs, and Docker logs are separate screens. One view filtered by project, with level and a “since I connected” cursor, is the screen you open when the crash-loop banner is telling the truth.

### Background refresh that respects the machine

When the user is in Terminal or editing a file, stop the dashboard poll. When they come back, refresh once. This is the same change as item 4 in the fix list, and it is also the feature that makes the app feel calm on a 2-core dev box like butru.

## Leave for later

Synthetic load tests, Gemini advice, and Google Drive backup are already large. More AI panels and more cloud targets will not fix the false crash-loop banner, the mixed activity feed, or the sudo poll. Build those after the live data on each screen is something you can trust.
