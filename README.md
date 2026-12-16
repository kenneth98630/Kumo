<div align="center">

<img src="TransitApp/Assets.xcassets/AppIcon.appiconset/AppIcon.png" width="118" height="118" alt="Kumo App Icon" style="border-radius: 26px;" />

# Kumo

**Zero-Backend Native Hong Kong Bus Commute Radar for iOS & Android**  
*Real-time KMB & Citybus ETAs, offline SQLite 1-transfer routing, interactive Home/Lock Screen widgets, and GPS transfer auto-relay.*

[![iOS CI](https://github.com/kenneth98630/Kumo/actions/workflows/build-ipa.yml/badge.svg)](https://github.com/kenneth98630/Kumo/actions/workflows/build-ipa.yml)
[![Android CI](https://github.com/kenneth98630/Kumo/actions/workflows/build-android-apk.yml/badge.svg)](https://github.com/kenneth98630/Kumo/actions/workflows/build-android-apk.yml)
[![iOS Release](https://img.shields.io/badge/iOS-v0.8.2%20IPA-7CC6FE?logo=apple&logoColor=white)](https://github.com/kenneth98630/Kumo/releases/tag/v0.8.2)
[![Android Release](https://img.shields.io/badge/Android-v0.8.2%20Signed%20APK-4ADE80?logo=android&logoColor=white)](https://github.com/kenneth98630/Kumo/releases/tag/android-v0.8.2)
[![License](https://img.shields.io/badge/License-MIT-9A9EA9)](LICENSE)

[Download iOS v0.8.2](https://github.com/kenneth98630/Kumo/releases/tag/v0.8.2) · [Download Android v0.8.2](https://github.com/kenneth98630/Kumo/releases/tag/android-v0.8.2) · [All Releases](https://github.com/kenneth98630/Kumo/releases) · [Architecture](#-architecture) · [Engineering Highlights](#-engineering-highlights) · [Build & Run](#-build--installation)

</div>

---

## Overview

**Kumo** is a dual-platform, **100% native** mobile commute radar for Hong Kong's franchised bus network (**KMB / Long Win** and **Citybus**), built separately in **SwiftUI + WidgetKit (iOS 17+)** and **Kotlin + Jetpack Compose + Glance (Android 8.0+)** with 1:1 UX and visual parity.

Instead of opening ad-heavy transit apps and manually searching routes every day, Kumo runs an **offline SQLite3 spatial index** directly on-device and surfaces the fastest direct or **1-transfer** bus options to your saved destinations (**Home / School / Work**) directly on your Home Screen and Lock Screen widgets—with **zero backend servers, zero paid Maps APIs, and zero third-party iOS dependencies**.

---

## Key Features

- **Zero-Click Commute Radar**: Computes direct and **1-transfer** routes locally in SQLite with **4-layer sanity pruning**, **KMB `stop-eta` batch pre-filtering**, **Leg-2 live ETA verification**, and section-fare price-priority sorting, filtering out uncatchable departures using urban detour walk-time estimation (`1.3×` factor).
- **HK-Wide Offline Search & Nearby Live Board**: Search all 3,760+ Hong Kong KMB/LWB/Citybus routes offline by route number, destination, or stop name; open full ordered stop lists with direction switching, nearest-stop highlighting, on-tap live ETAs, and section fares.
- **Joint-Operated & Multi-Branch Merging**: Concurrently fetches KMB & Citybus real-time ETA APIs (`TaskGroup` on iOS / `Coroutines async` on Android), merging alternating cross-harbour departures (e.g., Routes `619`, `671`, `101`) with per-operator tags (`九` / `城`) and combining all valid `serviceType` branches serving the same segment into a single card.
- **Interactive Multi-Destination Widgets**:
  - **One-Tap Destination Cycling**: Tap the top-left destination pill on any 2×2 or 4×2 widget to cycle `Home → School → Work` without launching the app (`CycleDestinationIntent` / Glance `ActionCallback`).
  - **Instant Refresh**: Tap the top-right orb for on-demand GPS + live ETA updates.
  - **iOS Lock Screen (`accessoryRectangular`)**: Monochrome vibrant-ready layout tracking the active destination automatically.
- **Custom Pinned Routes & GPS Transfer Auto-Relay**:
  - 5-step local SQLite wizard to pin direct or **2-leg transfer routes** (with automatic nearest-GPS boarding stop detection and `250m` transfer hub route recommendations prioritizing routes that reach within `800m` of your destination).
  - **Auto-Relay at Transfer Hub**: When GPS detects arrival at your Leg 2 transfer stop (`≤ 300m` to Leg 2 boarding, `> 500m` from Leg 1 boarding), both the app and widgets automatically promote **Leg 2 (`★ 轉乘續程`)** to the primary countdown.
- **Dual-Theme Design System**: *Sky Cloud Pastel* (Light `#FAFCFF` + `#7CC6FE` + `#FFAEC9`) × *Pure Neutral Graphite* (Dark `#151619` + `#1E2025` + monochrome `#F2F3F5` primary controls), tabular monospaced digits, and built-in on-device Developer Diagnostics.

---

## Native Platform Parity

| Capability | iOS (`TransitApp/` + `Shared/`) | Android (`android/`) |
| :--- | :--- | :--- |
| **Language & UI** | Swift 5.0 · SwiftUI · iOS 17+ | Kotlin 1.9 · Jetpack Compose (Material 3) · API 26–35 |
| **Interactive Widgets** | WidgetKit (`AppIntentConfiguration`, 2×2 / 4×2 / Lock Screen) | Jetpack Glance 1.1 (`SizeMode.Exact`, resizable 2×2 / 4×2) |
| **Offline Spatial DB** | Pre-bundled immutable `SQLite3` (`?immutable=1`, `< 3 MB` Widget RAM) | Native `SQLiteDatabase` (`bus_index.sqlite`) |
| **Map & Geocoding** | Native `MapKit` + `MKLocalSearch` (Zero API Key) | `osmdroid` (OpenStreetMap) + Nominatim / `Geocoder` (Zero API Key) |
| **Location Engine** | `@MainActor` `CLLocationManager` + cached fallback | Native `LocationManager` GPS + Network (Zero GMS dependency) |
| **CI/CD & Signing** | `XcodeGen` + GitHub Actions `macos-15` → `.ipa` (`plutil` verified) | Gradle 8.7 + GitHub Actions `ubuntu-latest` → Signed Release `.apk` |

---

## Architecture

```mermaid
flowchart TB
    subgraph iOS["iOS Native (SwiftUI + WidgetKit)"]
        iApp["TransitApp<br/>MapKit · 5-Step Pinned Wizard · Debug"]
        iWid["TransitWidgetExtension (&lt;30MB)<br/>AppIntentConfiguration · KUMO2 Sync"]
        iDB["Bundled Immutable SQLite3<br/>(?immutable=1, zero WAL/SHM)"]
        iApp --> iDB
        iWid --> iDB
    end

    subgraph Android["Android Native (Compose + Glance)"]
        aApp["MainActivity (Material 3)<br/>osmdroid Map · Battery Guide · Debug"]
        aWid["KumoGlanceWidget (2×2 / 4×2)<br/>CycleDestination &amp; Refresh Callbacks"]
        aDB["Local SQLite3 + Atomic JSON Store"]
        aApp --> aDB
        aWid --> aDB
    end

    subgraph OpenData["Hong Kong Government Open Data (Free, No API Key)"]
        KMB["KMB / LWB Real-Time ETA<br/>data.etabus.gov.hk"]
        CTB["Citybus v2 Real-Time ETA<br/>rt.data.gov.hk"]
        IDX["Daily Route &amp; Stop Index<br/>data.hkbus.app"]
    end

    iApp & iWid & aApp & aWid -->|Concurrent HTTPS JSON| KMB
    iApp & iWid & aApp & aWid -->|Concurrent HTTPS JSON| CTB
    iApp & aApp -.->|Daily Index Sync / CI Pre-Build| IDX
```

---

## Engineering Highlights

| Challenge | Engineering Solution |
| :--- | :--- |
| **Free Apple ID App Group Sandbox Isolation (`iOS v0.5.0 → v0.8.2`)** | Free Apple ID sideloading strips `com.apple.security.application-groups`, isolating the Widget Extension from the Main App. Solved end-to-end with two mechanisms: **(1)** CI (`scripts/build_bundled_index.py`) pre-builds a WAL-free `bus_index.sqlite` bundled inside `TransitApp.app`, opened via `SQLITE_OPEN_READONLY \| SQLITE_OPEN_URI \| SQLITE_OPEN_FULLMUTEX` with `?immutable=1`; **(2)** `WidgetSyncCode.swift` encodes user destinations & pinned routes into an ultra-compact tear-proof **`KUMO2:`** zlib + Base64URL sync code with SHA-256 anti-overwrite caching, pasted once into `KumoWidgetConfigurationIntent` (while paid accounts auto-sync seamlessly via App Group). |
| **WidgetKit 30 MB Memory Red Line** | Excluded the 8+ MB JSON downloader/decoder from `TransitWidgetExtension` at compile time via `#if !WIDGET_EXTENSION` (`SWIFT_ACTIVE_COMPILATION_CONDITIONS`). Widgets execute indexed bounding-box SQLite queries and lightweight `LinearGradient` backgrounds (`< 3 MB` RAM). |
| **Offline 1-Transfer Routing & 4-Layer Sanity Pruning** | Implemented a **200m spatial grid-hash join** over SQLite `route_stops` (`BusIndexStore.findOneTransferRoutes` in both Swift & Kotlin) with `250m` hub matching, `1.45× + 800m` detour pruning, 18-slot route diversity quotas, batch KMB `stop-eta` pre-filtering, and mandatory Leg-2 live ETA verification. |
| **Real-World Open-Data Resilience** | Handled mixed `String`/`Int` `serviceType` fields across 3,760 HK routes via custom `FlexibleString` decoding, empty-string CTB `"九巴時段"` entries, and ATS-blocking HTTP redirects, verified against live endpoints via `scripts/verify_radar.py`. |
| **Zero-GMS & Persistent Signed Android CI** | Built Android location strictly on native `LocationManager` (compatible with both HK global and Mainland China devices without Google Play Services) and automated Release APK signing via encrypted GitHub Secrets so users receive seamless in-place updates. |

---

## Repository Structure

```text
Kumo/
├── project.yml                         # Declarative XcodeGen spec (iOS 17+, Swift 5.0)
├── .github/workflows/
│   ├── build-ipa.yml                   # macOS CI: pre-builds SQLite + Release .ipa + plutil checks
│   └── build-android-apk.yml           # Ubuntu CI: decodes keystore + signed Kumo-android.apk
├── scripts/
│   ├── build_bundled_index.py          # Pre-compiles immutable KMB/CTB SQLite DB for iOS CI
│   └── verify_radar.py                 # Live KMB/Citybus API & routing regression verifier
├── Shared/                             # iOS Shared Core (Models, SQLite, ETA, RadarEngine, WidgetSyncCode)
├── TransitApp/                         # iOS Main App (SwiftUI Views, MapKit Picker, Pinned Wizard, Debug)
├── TransitWidgetExtension/             # iOS WidgetKit (AppIntentConfiguration, 2×2 / 4×2 / Lock Screen)
└── android/                            # Pure Native Android Project (Kotlin, Compose M3, Glance, SQLite, osmdroid)
```

---

## Build & Installation

### iOS (iOS 17+)
1. Download `TransitApp-unsigned.ipa` from [iOS Release `v0.8.2`](https://github.com/kenneth98630/Kumo/releases/tag/v0.8.2) ([Direct IPA Download](https://github.com/kenneth98630/Kumo/releases/download/v0.8.2/TransitApp-unsigned.ipa)).
2. Install via **Sideloadly** (keep *Use automatic bundle ID* enabled; do **not** remove App Extensions) or build directly in Xcode after `xcodegen generate`.
3. *(Free Apple ID users)*: After configuring your destinations in Kumo, tap **Copy Widget Sync Code (`KUMO2:...`)**, then long-press any Kumo Home Screen widget → **Edit Widget** → paste once to sync all widgets.

### Android (Android 8.0+)
1. Download the signed `Kumo-android.apk` from [Android Release `android-v0.8.2`](https://github.com/kenneth98630/Kumo/releases/tag/android-v0.8.2) ([Direct APK Download](https://github.com/kenneth98630/Kumo/releases/download/android-v0.8.2/Kumo-android.apk)) and install directly on any Android device (no Play Services required).
2. *(Recommended for MIUI / OneUI / ColorOS)*: Open **Settings → Ignore Battery Optimization** inside Kumo to keep background widget refreshes responsive.

### Local API & Routing Verifier
```bash
python scripts/verify_radar.py --from 22.2800,114.1845 --to 22.3122,114.2251 --radius 500
```

---

## Data Attribution & License

- Real-time bus arrival data is sourced from the **HKSAR Government Open Data Portal (`DATA.GOV.HK`)** — KMB / Long Win Bus and Citybus public APIs.
- Static route/stop mappings utilize the open-source [hk-bus-crawling](https://github.com/hkbus/hk-bus-crawling) dataset.
- Released under the [MIT License](LICENSE).
