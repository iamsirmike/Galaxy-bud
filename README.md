# Galaxy Buds for macOS

A tiny native menu bar app that gives Samsung Galaxy Buds the controls macOS leaves out:
per-bud battery, noise control, EQ, touch controls and Find My Earbuds — without the Samsung app,
without a phone.

It talks to the buds over the same Bluetooth RFCOMM control protocol the official app uses
(ported from [GalaxyBudsClient](https://github.com/timschneeb/GalaxyBudsClient)), so changes you
make here are real device settings and survive reconnects.

Built with SwiftUI + IOBluetooth. No dependencies, no network access, no telemetry.

<p align="center">
  <img src="docs/menu-light.png" alt="The menu in light mode: battery rings, noise control, equalizer, touch controls" width="320">
  <img src="docs/menu-dark.png" alt="The menu in dark mode: battery rings, noise control, equalizer, touch controls" width="320">
</p>

## Features

- **Battery** for the left bud, right bud and the case, with charging and in-ear/in-case state.
  The lowest bud level also shows next to the menu bar icon.
- **Noise control** — Off / Noise canceling / Ambient, plus the ambient level slider (0–2)
  and Voice Detect with its 5/10/15-second timeout.
- **Equalizer** — Normal, Bass boost, Soft, Dynamic, Clear, Treble boost.
- **Touch controls** — lock the touchpads, and pick what touch-and-hold does on each bud
  (voice assistant, noise control, volume, Spotify).
- **Find My Earbuds** — makes both buds ring.
- Reflects changes made *on* the buds (e.g. touch-and-hold switching noise mode) live.
- Liquid Glass UI on macOS 26+, with a translucent fallback on older releases.

## Requirements

- macOS 13 or later (Liquid Glass styling needs macOS 26+)
- Swift 5.9+ toolchain (Xcode command line tools)
- Galaxy Buds+ or later. Developed and tested against **Galaxy Buds2 Pro**; the extended-status
  layout is the Buds Live–and–later one, so other recent models should work, and some fields
  (ambient level, Voice Detect) are Buds2 Pro–specific.

## Build and install

```bash
./build.sh
```

That compiles a release binary, renders the app icon, assembles `build/GalaxyBuds.app`, and
ad-hoc code-signs it. Then:

```bash
cp -R build/GalaxyBuds.app /Applications/ && open /Applications/GalaxyBuds.app
```

The app is an `LSUIElement` agent — no Dock icon, no window, just the menu bar item.
macOS will ask for Bluetooth permission the first time it connects.

To run it straight from the build directory instead:

```bash
open build/GalaxyBuds.app
```

## How it works

The buds expose a Serial Port Profile service under UUID
`2e73a4ad-332d-41fc-90e2-16bef06523f2`. Each message is framed as:

```
0xFD | size (u16 LE: id + payload + crc) | id | payload | crc16 (LE) | 0xDD
```

with CRC-16/CCITT (poly `0x1021`, init `0`). On connect the app sends `MANAGER_INFO`
(`0x88`, payload `01 01 22`) as a handshake; the buds answer with `EXTENDED_STATUS_UPDATED`
(`0x61`) and then push `STATUS_UPDATED` (`0x60`) as battery and placement change.

Two deliberate design choices in [BudsConnection.swift](Sources/GalaxyBuds/BudsConnection.swift):

- **It only rides on an existing audio connection.** The app registers for IOBluetooth
  connect/disconnect notifications and opens the control channel only once macOS reports the
  buds connected — opening a channel to absent buds blocks for ~15 seconds.
- **Everything is async and main-actor bound.** The synchronous IOBluetooth calls spin a nested
  run loop, which aborts SwiftUI layout. Channel opening is polled on a timer as well, because
  `rfcommChannelOpenComplete` does not always arrive (the same quirk GalaxyBudsClient works around).

The channel is closed on quit: leaving it open makes the buds refuse the next one.

## Layout

| Path | What it is |
| --- | --- |
| [Sources/GalaxyBuds/Protocol.swift](Sources/GalaxyBuds/Protocol.swift) | Frame encode/decode, CRC, message IDs, and the enums for every setting |
| [Sources/GalaxyBuds/BudsConnection.swift](Sources/GalaxyBuds/BudsConnection.swift) | RFCOMM link, connection lifecycle, status parsing, commands |
| [Sources/GalaxyBuds/GalaxyBudsApp.swift](Sources/GalaxyBuds/GalaxyBudsApp.swift) | `MenuBarExtra` entry point and the whole menu view |
| [Sources/GalaxyBuds/Components.swift](Sources/GalaxyBuds/Components.swift) | Cards, battery rings, chips, glass helpers, native pop-up menu |
| [Sources/GalaxyBuds/Snapshot.swift](Sources/GalaxyBuds/Snapshot.swift) | Renders the menu with sample data to PNGs, for checking layout without buds |
| [Tools/budscmd/main.swift](Tools/budscmd/main.swift) | CLI for poking raw protocol messages at the buds |
| [Tools/make-icon.swift](Tools/make-icon.swift) | Draws the 1024px app icon |
| [probe.swift](probe.swift) | Standalone single-file script that was the starting point: connect and read battery |
| [build.sh](build.sh) | Build, icon, bundle, sign |

## Development

### Previewing the UI without buds

Render the menu to PNGs with sample data, in light and dark plus the disconnected state:

```bash
.build/arm64-apple-macosx/release/GalaxyBuds --snapshot /tmp/shots
```

`ImageRenderer` can't capture window-server effects, so glass is disabled for those. For a true
screenshot including Liquid Glass, it puts a real window on screen and uses `screencapture`
(this needs Screen Recording permission for the launching terminal):

```bash
.build/arm64-apple-macosx/release/GalaxyBuds --live-snapshot /tmp/menu.png --dark
```

The two screenshots at the top of this README were made that way.

### Reverse-engineering new commands

`budscmd` opens the control channel, sends raw messages, prints every reply, then reconnects and
diffs the extended status so you can see which byte a command moved:

```bash
swiftc -O -o build/budscmd Tools/budscmd/main.swift Sources/GalaxyBuds/Protocol.swift -framework IOBluetooth
build/budscmd --address AA-BB-CC-DD-EE-FF 86:03 7a:00
```

Arguments are `<id>[:<hex payload>]` with everything in hex — above: EQ preset 3, then Voice
Detect off. Both `budscmd` and `probe.swift` require your buds' Bluetooth address and have no
default: pass `--address` to `budscmd`, or give `probe.swift` the address as its only argument.
Find it in System Settings → Bluetooth → the buds' info panel.

### Running a debug build

```bash
swift build
.build/arm64-apple-macosx/debug/GalaxyBuds
```

State transitions and received statuses are logged with `NSLog`, so `log stream --predicate
'eventMessage CONTAINS "GalaxyBuds"'` shows what the connection is doing.

## Known limitations

- One pair of buds at a time; the first device whose name contains "Galaxy Buds" wins.
- Touch-and-hold custom actions (wire values 5 and 6) are readable but not settable from the UI.
- No preferences, no launch-at-login — add it yourself in System Settings → General → Login Items.
- Ad-hoc signed only, so Gatekeeper will complain if you move the app between Macs.

## Credits

Protocol details ported from [GalaxyBudsClient](https://github.com/timschneeb/GalaxyBudsClient)
by Tim Schneeberger. This project is not affiliated with or endorsed by Samsung.
