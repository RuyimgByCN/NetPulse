# NetPulse

[简体中文](README.md) | **English**

[![Release](https://img.shields.io/github/v/release/RuyimgByCN/NetPulse)](https://github.com/RuyimgByCN/NetPulse/releases)
[![macOS](https://img.shields.io/badge/macOS-13.0%2B-blue)](https://github.com/RuyimgByCN/NetPulse)
[![Memory](https://img.shields.io/badge/Physical%20Footprint-~12%20MB-brightgreen)](https://github.com/RuyimgByCN/NetPulse)

An ultra-low-memory, high-performance native macOS menu bar monitor for real-time network speed and per-app traffic.

Built with a **C core (`CNetCore`)** for network sampling and SQLite storage, and pure **AppKit + CoreGraphics + CoreText** for the UI — zero SwiftUI or third-party dependencies, with a measured idle Physical Footprint of only **~12 MB**.

![NetPulse Preview](docs/images/preview-en.png)

## Core Features

- **Menu Bar Real-Time Speed**: Dual-row monospaced digits rendered directly via CoreText with dynamic minimum width, supporting byte (`KB/s` / `MB/s`) and bit (`Kbps` / `Mbps`) units, compact mode, idle dimming, and high-traffic color highlighting. Up/down arrows (`↑` / `↓`) are hidden by default and can be toggled in Preferences.
- **Floating Speed Window**: A draggable frosted-glass pill showing real-time upload/download speeds with remembered screen position, dynamic minimum width, and independently hideable arrows. Click to open the per-app traffic list; both the menu bar item and the floating window can be enabled or disabled independently in Preferences or the context menu.
- **Accurate Under Proxy / VPN (No Double-Counting)**:
  - Global speeds read 64-bit physical NIC counters via `sysctl(NET_RT_IFLIST2)`, filtering virtual interfaces (`lo*`, `utun*`, `feth*`, `awdl*`, etc.) so system proxies or TUN mode never double-count traffic.
  - Automatically detects and isolates proxy core processes (`verge-mihomo`, `clash`, `mihomo`, `surge`, `sing-box`, `zerotier-one`, etc.), with right-click support to mark or unmark any app row as a proxy process.
- **Per-App Speed & Traffic Tracking**: Manages `/usr/bin/nettop` via PTY line-buffered streaming, supporting sorting by **Total / Down / Up**, hiding system/proxy processes, and one-click tracking toggle.
- **24-Hour Usage & History Statistics**: Hourly aggregation persisted to SQLite WAL; the main popover displays today's 24-hour upload/download bar chart and totals, while the dedicated History window supports clicking bars for hourly drill-down and CSV export.
- **On-Demand Egress IP & Latency Probe**: Queries public egress IP, region, and latency only when privacy info is expanded (displays both Direct and Proxy exits when using a proxy), with zero background polling.
- **Daily / Monthly Data Quota Alerts**: Sends native macOS notifications when usage reaches 80% or 100% of your configured limits.
- **Bilingual UI & Update Check**: Follows the system language by default with live switching between Simplified Chinese and English, plus built-in version display and on-demand Check for Updates.
- **Smooth In-Place Upgrades**: Launching a new version gracefully terminates any running previous instance to prevent duplicate processes or double menu bar icons.

## Editions

- **NetPulse (Full)**: Real-time speed, floating window, per-app traffic tracking, 24H / history statistics, and dual-exit IP probe.
- **NetPulse Lite**: Minimal menu-bar-only edition (physical NIC anti-double-counting, unit/compact/arrow toggles, pause, launch at login, bilingual UI) with no `nettop` process sampling or SQLite database.

## Download & Installation

### Homebrew (Recommended)

```bash
brew tap ruyimgbycn/tap
brew install --cask netpulse        # Full edition
# Or install the minimal Lite edition:
brew install --cask netpulse-lite
```

### Manual DMG Download

Download the DMG installer for your Mac architecture from [Releases](https://github.com/RuyimgByCN/NetPulse/releases):

- Full Edition: `NetPulse-v<version>-universal.dmg` / `NetPulse-v<version>-arm64.dmg` / `NetPulse-v<version>-x86_64.dmg`
- Lite Edition: `NetPulseLite-v<version>-universal.dmg` / `NetPulseLite-v<version>-arm64.dmg` / `NetPulseLite-v<version>-x86_64.dmg`

Drag the `.app` into Applications to install. Because builds use local ad-hoc signing, if macOS Gatekeeper reports that the developer cannot be verified or the app is damaged on first launch, run once:

```bash
xattr -cr /Applications/NetPulse.app
# If you installed the Lite edition:
xattr -cr "/Applications/NetPulse Lite.app"
```

## Build from Source

Requirements: macOS 13.0+, Xcode / Swift 5.10+.

```bash
# Run C core unit tests
swift test

# Build Full edition universal / arm64 / x86_64 DMGs to dist/
./scripts/build_app.sh

# Build Lite edition universal / arm64 / x86_64 DMGs to dist/
./scripts/build_lite.sh
```
