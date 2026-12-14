<div align="center">

<img src="TransitApp/Assets.xcassets/AppIcon.appiconset/AppIcon.png" width="116" height="116" alt="Kumo App Icon" style="border-radius: 26px;" />

# Kumo

**Zero-Backend Hong Kong Bus Commute Radar for iOS**  
*Real-time KMB & Citybus ETAs, offline SQLite 1-transfer routing, interactive WidgetKit switching, and GPS transfer auto-relay.*

[![CI Build](https://github.com/kenneth98630/TransitApp/actions/workflows/build-ipa.yml/badge.svg)](https://github.com/kenneth98630/TransitApp/actions/workflows/build-ipa.yml)
[![Latest Release](https://img.shields.io/github/v/release/kenneth98630/TransitApp?color=7CC6FE&label=Release)](https://github.com/kenneth98630/TransitApp/releases/latest)
[![Platform](https://img.shields.io/badge/iOS-17.0%2B-3B4B64?logo=apple&logoColor=white)](https://developer.apple.com/ios/)
[![Swift](https://img.shields.io/badge/Swift-5.0%20%7C%20SwiftUI%20%7C%20WidgetKit-F05138?logo=swift&logoColor=white)](https://swift.org)
[![Dependencies](https://img.shields.io/badge/Dependencies-0%20External-4ADE80)](project.yml)
[![License](https://img.shields.io/badge/License-MIT-9A9EA9)](LICENSE)

[Download Latest IPA](https://github.com/kenneth98630/TransitApp/releases/latest) · [Architecture](#-architecture) · [Engineering Highlights](#-engineering-highlights) · [Build & Run](#-build--installation)

</div>

---

## Overview

**Kumo** is a native iOS commute assistant designed for Hong Kong's franchised bus network (**KMB / Long Win** and **Citybus**). Instead of manually searching stops and routes inside ad-heavy official transit apps, Kumo runs an offline **SQLite3** spatial index directly on-device and surfaces the fastest ways to reach your saved destinations (**Home / School / Work**) right on your **Home Screen (2×2 & 4×2)** and **Lock Screen** widgets.

Built with **zero third-party dependencies** and **zero backend server cost**, Kumo consumes Hong Kong Government Open Data (`DATA.GOV.HK`) directly over HTTPS and ships via a reproducible **XcodeGen + GitHub Actions macOS CI** pipeline.

---

## Key Features

- **Zero-Click Commute Radar**: Uses CoreLocation + local SQLite spatial queries to find direct and **1-transfer** bus routes from nearby stops to your active destination, filtering out uncatchable departures based on walking time (`1.3×` urban street detour factor).
- **Joint-Operated Route Merging**: Concurrently fetches KMB and Citybus ETA APIs via Swift Structured Concurrency (`withTaskGroup`), merging and deduplicating alternating cross-harbour schedules (e.g., Routes `619`, `671`, `101`) with per-operator badges.
- **Interactive Widgets (`iOS 17+ AppIntents`)**:
  - **One-Tap Destination Cycling**: Tap the top-left destination pill on any 2×2 or 4×2 widget to cycle `Home → School → Work` without launching the app (`CycleDestinationIntent`).
  - **Instant Refresh**: Tap the top-right orb (`RefreshRadarIntent`) for on-demand GPS + ETA updates.
  - **Lock Screen (`accessoryRectangular`)**: Monochrome vibrant-ready layout that tracks the active destination automatically.
- **Custom Pinned Routes & Transfer Auto-Relay**:
  - Manually pin favorite direct or **2-leg transfer routes** using instant local SQLite search with automatic nearest-stop GPS highlighting and `250m` transfer hub recommendations.
  - **GPS Transfer Auto-Relay**: When Kumo detects arrival at your Leg 2 transfer hub (`≤ 300m` to Leg 2 stop, `> 500m` from Leg 1 stop), both the app and widgets automatically switch to show **Leg 2 (`★ 轉乘續程`)** as the primary countdown.
- **Dual-Theme Design System**: *Sky Cloud Pastel* (Light) × *Pure Neutral Graphite* (Dark), synced across the Main App and Widget Extension with SF Pro Rounded, `.monospacedDigit()`, `.contentTransition(.numericText())`, and `accessibilityReduceMotion` support.
- **Built-In On-Device Diagnostics**: Includes a Developer Debug sheet displaying live GPS accuracy/latency, App Group container health, SQLite stop/route counts, and the last 10 KMB/CTB HTTP requests with one-tap report export.

---

## Architecture

```mermaid
flowchart TB
    subgraph Device["iPhone (iOS 17+)"]
        App["TransitApp (SwiftUI)<br/>MapKit Picker · Pinned Wizard · Diagnostics"]
        Widget["TransitWidgetExtension (WidgetKit &lt; 30MB)<br/>2×2 Small · 4×2 Medium · Lock Screen · AppIntents"]

        subgraph Shared["Shared Core Layer (Zero External Dependencies)"]
            Engine["RadarEngine<br/>Direct + 1-Transfer · Auto-Relay · Scoring"]
            SQLite["BusIndexStore (C SQLite3)<br/>Spatial Bounding-Box + 200m Grid Hash"]
            ETA["BusETAClient (async/await)<br/>TaskGroup Concurrency · Joint-Route Merge"]
            Group["AppGroupStore<br/>Dynamic CMS Provisioning Parser · UserDefaults"]
        end

        App --> Engine
        Widget --> Engine
        Engine --> SQLite
        Engine --> ETA
        Engine --> Group
        SQLite --> Group
    end

    subgraph OpenData["Hong Kong Open Data (Free, No API Key)"]
        KMB["KMB / LWB ETA API<br/>data.etabus.gov.hk"]
        CTB["Citybus v2 ETA API<br/>rt.data.gov.hk"]
        Static["Daily Bus Route/Stop Index<br/>data.hkbus.app"]
    end

    ETA -->|HTTPS JSON| KMB
    ETA -->|HTTPS JSON| CTB
    App -.->|Main App Only<br/>#if !WIDGET_EXTENSION| Static
```

---

## Engineering Highlights

| Area | Engineering Challenge | Solution Implemented |
| :--- | :--- | :--- |
| **WidgetKit Memory Safety** | iOS enforces a strict **30 MB RAM limit** on Widget Extensions; parsing an ~8 MB full-city bus JSON inside a widget causes OOM crashes. | Compiled the JSON downloader & decoder under `#if !WIDGET_EXTENSION` (`SWIFT_ACTIVE_COMPILATION_CONDITIONS`). The Main App builds a compact `SQLite3` DB in the shared App Group container; Widgets run indexed bounding-box SQL queries using `< 3 MB` RAM and lightweight `LinearGradient` backgrounds. |
| **Offline 1-Transfer Routing** | Computing bus transfers without paid Google Directions APIs while keeping mobile query latency sub-second. | Implemented a 200m spatial grid-hash join (`BusIndexStore.findOneTransferRoutes`) over SQLite `route_stops`, matching transfer hubs within `180m` walking distance and pruning geographic detours (`1.9×` direct distance cap). |
| **Resilient API Parsing** | Real-world HK open-data feeds contain mixed JSON types (`serviceType` as both `String` and `Int`), empty string ETAs (`"九巴時段"`), and HTTP ATS redirects. | Built a custom `FlexibleString` `Decodable` wrapper, dual-endpoint HTTPS fallback, and a standalone Python verifier (`scripts/verify_radar.py`) tested against live KMB/CTB payloads. |
| **Dynamic App Group Resolution** | Sideloading tools (Sideloadly / SideStore) rewrite Bundle IDs & App Group entitlements for free Apple IDs, breaking hardcoded group IDs. | `AppGroupStore` slices the binary CMS wrapper of `embedded.mobileprovision` directly on `Data` (`<?xml`…`</plist>`) to read the exact signed `com.apple.security.application-groups` entitlement at runtime, with Info.plist and Bundle ID fallbacks. |
| **Reproducible macOS CI/CD** | Developing an iOS app from a Windows workstation without a local Mac. | Declarative `XcodeGen` (`project.yml`) + GitHub Actions (`macos-15`) pipeline builds Release unsigned `.ipa` artifacts and runs automated `plutil` verification on embedded `.appex` and `Info.plist` keys on every push. |

---

## Tech Stack

- **Language & UI**: Swift 5.0, SwiftUI, WidgetKit, AppIntents, MapKit, CoreLocation
- **Storage**: Native C `SQLite3` (`SQLITE_OPEN_FULLMUTEX`), App Groups (`UserDefaults` + shared container)
- **Networking**: `URLSession` with Swift Concurrency (`async/await`, `TaskGroup`)
- **Build & Tooling**: XcodeGen (`project.yml`), GitHub Actions (`macos-15`), Python 3 (`scripts/verify_radar.py`)

---

## Project Structure

```text
TransitApp/
├── project.yml                         # Declarative XcodeGen spec (iOS 17+, App + Widget targets)
├── .github/workflows/build-ipa.yml     # Automated macOS CI -> Release unsigned .ipa + plutil checks
├── scripts/verify_radar.py             # Live KMB/Citybus API & routing algorithm verifier
├── Shared/                             # Compiled into both Main App & Widget Extension
│   ├── Config/AppConstants.swift       # Endpoints, walking speed & detour constants
│   ├── Models/                         # Codable domain models (backward-compatible decoding)
│   ├── Storage/
│   │   ├── AppGroupStore.swift         # Dynamic CMS provisioning App Group resolver & persistence
│   │   ├── BusIndexStore.swift         # Native SQLite3 spatial index + 1-transfer grid-hash engine
│   │   └── DebugLogger.swift           # Thread-safe actor logging GPS & last 10 API latencies
│   ├── Services/
│   │   ├── BusETAClient.swift          # Concurrent KMB + Citybus ETA client & joint-route merger
│   │   ├── LocationProvider.swift      # @MainActor CoreLocation with timeout & cached fallback
│   │   └── RadarEngine.swift           # Scoring, pinned priority, deduplication & transfer auto-relay
│   ├── Theme/ThemeTokens.swift         # Pastel Lab × Pure Graphite dual-theme tokens
│   └── Components/OperatorBadge.swift  # KMB / Citybus / Joint-route badges
├── TransitApp/                         # Main iOS App target (Views, ViewModel, MapPicker, Debug UI)
└── TransitWidgetExtension/             # WidgetKit Extension (Small, Medium, Lock Screen, AppIntents)
```

---

## Build & Installation

### Option 1: Install Pre-Built IPA (No Mac Required)
1. Download `TransitApp-unsigned.ipa` from [GitHub Releases](https://github.com/kenneth98630/TransitApp/releases/latest).
2. Sideload onto an iPhone (iOS 17+) using **Sideloadly** (keep *Use automatic bundle ID* enabled; do **not** remove App Extensions).
3. Trust your Apple ID profile in **Settings → General → VPN & Device Management** and enable **Developer Mode**.

### Option 2: Build from Source with Xcode (macOS)
```bash
brew install xcodegen
xcodegen generate
open TransitApp.xcodeproj
```
Select your signing team for both `TransitApp` and `TransitWidgetExtension`, then build & run on an iOS 17+ device.

### Local Algorithm Verification (Windows / macOS / Linux)
Test the KMB + Citybus spatial matching and live ETA merging directly from the terminal:
```bash
python scripts/verify_radar.py --from 22.2800,114.1845 --to 22.3122,114.2251 --radius 500
```

---

## Data Attribution & License

- Real-time bus arrival data is sourced from the **HKSAR Government Open Data Portal (`DATA.GOV.HK`)** — KMB / Long Win Bus and Citybus public APIs.
- Daily static route/stop mappings utilize the open-source [hk-bus-crawling](https://github.com/hkbus/hk-bus-crawling) dataset.
- Released under the [MIT License](LICENSE).
