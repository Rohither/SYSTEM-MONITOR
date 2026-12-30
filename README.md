# SYSTEM MONITOR

A native **macOS 26 Liquid Glass** live system monitor built with Swift 6.2, SwiftUI, and `Swift Charts`.

![macOS 13–27+](https://img.shields.io/badge/macOS-13%E2%80%9327%2B-blue)
![Universal](https://img.shields.io/badge/Arch-Universal%20(arm64%20%2B%20x86__64)-green)
![Swift 6.2](https://img.shields.io/badge/Swift-6.2-orange)
![SwiftUI](https://img.shields.io/badge/UI-Liquid%20Glass-purple)

## Features

- **Wi-Fi & Ethernet Speedometers** — Separate live download/upload speedometer gauges with animated needles, auto-scaling dials, tabular digit readouts, IP/MAC details, and `CoreWLAN` radio diagnostics (SSID, RSSI, noise, band, channel, Tx link rate, security).
- **Accurate Internet Speed Test** — Multi-stream test powered by `speed.cloudflare.com` (median Ping, Jitter, parallel Download & Upload streams discarding TCP slow-start warmup, peak speeds, live curve, readiness badges, and test history). Available directly in **Overview** and **Network**.
- **Background & App Internet Monitor** — Live per-process RX/TX tracking via `/usr/bin/nettop`, enriched with active TCP/UDP endpoints and remote hosts from `/usr/sbin/lsof`, real app icons, search/filter/sort, and a slide-over inspector with **Reveal in Finder**, **Copy PID**, and confirmed **Quit**.
- **Processor Speed & Per-Core Activity** — Total CPU %, User/System/Idle breakdown, load averages, uptime, per-core utilization heat grid, and clock speed reporting.
- **Total System Power & Monthly Energy Ledger** — Live wattage via `AppleSMC` / `AppleSmartBattery` (with transparent model fallback when hardware rails are unavailable), **Uptime Total** energy (`Wh` / `kWh`), persistent boot-session storage across restarts (`~/Library/Application Support/SYSTEM MONITOR/power_usage.json`), and a **customizable monthly cycle start day** (`Day 1` – `Day 28`).
- **Memory & Per-Disk Diagnostics** — Activity Monitor-style RAM breakdown (App, Wired, Compressed, Cached, Free, Swap, Pressure) and top memory processes; horizontally scrollable per-disk selector showing live Read/Write speed, IOPS, latency, thermal status, SMART condition, and specific problem alerts.
- **Connected Devices Telemetry (`Devices` tab)** — Live detection and telemetry for **USB** (speed, bus power, VID:PID, serial), **Bluetooth** (battery %, AirPods L/R/Case levels, RSSI signal, firmware, MAC), **Thunderbolt / USB4** (link speed, mode, vendor), **Displays** (resolution, refresh rate Hz, scale, connection), **Audio** (sample rate, channels, transport, volume/mute), and cross-linked **External Drives** with a slide-over inspector and search/filter controls.
- **Menu Bar Live Ticker** — Configurable live readout right in the macOS menu bar with a compact popover dashboard.
- **Liquid Glass Themes** — Native macOS 26 `.glassEffect` UI with sleek frosted `.ultraThinMaterial` glass fallback on macOS 13–15, featuring **Aurora**, **Ocean**, **Solar**, and **Graphite** themes across Dark, Light, and System modes.

## Requirements

- **macOS 13.0 through macOS 27+** (Ventura, Sonoma, Sequoia, Tahoe, and newer — no maximum OS cap)
  - Native **Liquid Glass** on macOS 26 / 27+
  - Frosted `.ultraThinMaterial` glass fallback on macOS 13–15
- **Universal Binary:** runs natively on both **Apple Silicon (`arm64`)** and **Intel (`x86_64`)** Macs
- **Xcode 15+** / **Swift 6.2+** (for building from source; Xcode 26+ recommended to compile with Liquid Glass SDK)
- *(Optional)* `brew install smartmontools` for exact NVMe/SATA temperature, SSD wear %, bad sector counts, and power-on hours in **Memory & Disk**.

## Build & Run

### Build the `.app` Bundle
```bash
./scripts/build_app.sh
open "dist/SYSTEM MONITOR.app"
```

### Install to Applications
```bash
cp -R "dist/SYSTEM MONITOR.app" /Applications/
```

### Open in Xcode
```bash
open Package.swift
```

## Permissions Note

- Grant **Location** permission when prompted so macOS allows reading the current Wi-Fi network name (SSID) via `CoreWLAN`.
- All collectors run **without root privileges**.

## License

Released under the [MIT License](LICENSE).

## Credits

**Concept, design and created by : Remesh Chanakya**
Email: [chanakyavisuals@gmail.com](mailto:chanakyavisuals@gmail.com)
