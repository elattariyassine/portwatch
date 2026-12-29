<p align="center"><img src="brand/logo.svg" width="96" alt="Portwatch logo"></p>

<h1 align="center">Portwatch</h1>

<p align="center">Every localhost port, one click away.<br>A native macOS menu bar app for the dev servers you forgot were running.</p>

<p align="center"><a href="https://github.com/elattariyassine/portwatch/releases/latest/download/Portwatch.zip"><b>Download for macOS</b></a> · <a href="https://portwatch.elattariyassine.me">Website</a></p>

![The Portwatch website: a harbor at night where each dev server is a ship at its port, showing server names, memory use and a forgotten server being stopped](brand/hero.webp)

## Features

<p align="center"><img src="brand/panel.png" width="400" alt="The menu bar panel with made-up projects: four dev servers with port, uptime and memory, and a QR code to open one on a phone"></p>

- **Every dev server, by project.** Rows say `billing-api`, not `node 48213`, with uptime and memory for the whole process tree, as Activity Monitor counts it.
- **Who's connected.** A green dot shows a browser tab or client is connected right now.
- **Stops forgotten servers.** Optionally stops servers left idle for 30 minutes to 4 hours. Idle time only counts while you're at the Mac: sleep, a locked screen or the display turning off doesn't count. Pin a server to keep it alive.
- **Back in one click.** Stopped servers move to Recently stopped. Restart reruns the original command (`npm run dev`, `php artisan serve`, …) from the project folder in Terminal.
- **Open it on your phone.** A QR code for the server's network address. If the server only listens on localhost, Portwatch shows the flag to start it on the network instead. For Next.js it shows the `allowedDevOrigins` line to add.
- **Right-click a row** to open the project in your editor, Terminal or Finder, copy its URL, PID or start command, or force quit it.

## Install

1. Download [Portwatch.zip](https://github.com/elattariyassine/portwatch/releases/latest/download/Portwatch.zip), unzip it and move Portwatch to Applications.
2. Open it. The build isn't notarized yet, so macOS blocks the first launch:
   - **macOS 15 or later:** open System Settings → Privacy & Security and click **Open Anyway**.
   - **macOS 14:** right-click Portwatch, choose **Open**, then confirm.

Requires macOS 14 Sonoma or later on Apple silicon.

## How it works

Every five seconds Portwatch reads which processes listen on TCP ports (`lsof`) and the process table (`ps`). It climbs from each listener to the command that started it, skipping wrappers like `npm`, `pnpm` or `node`, and groups servers by their git project. It needs no special permissions, no helper tool and no admin password, and it never sends anything over the network.

## Build from source

Needs Xcode 16 (Swift 6).

```bash
swift test          # unit tests and end-to-end tests that start real servers
./bundle.sh         # builds build/Portwatch.app and build/Portwatch.zip
open build/Portwatch.app
```

`swift run Portwatch --snapshot out.png [dark] [settings] [qr=PORT] [filter=TEXT]` renders the panel to a PNG without opening the menu bar.

| Folder | What's in it |
|---|---|
| `Sources/PortwatchCore` | Scanning, process trees, idle tracking, recents, restart scripts |
| `Sources/Portwatch` | The SwiftUI menu bar app |
| `Tests` | Unit tests and end-to-end tests |
| `brand` | Logo, menu bar glyph and app icon |
| `site` | The landing page: one static HTML page and its 3D scene (`scene.js`, `three.js`) |

## Releasing

Push a version tag. The release workflow runs the tests, builds the app with that version and publishes `Portwatch.zip` as a GitHub Release. The website always links to the latest release.

```bash
git tag v0.3.0 && git push origin v0.3.0
```

## License

[MIT](LICENSE)
