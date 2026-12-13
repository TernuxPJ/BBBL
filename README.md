<p align="center">
  <img src="assets/branding/bbbl_banner.png" alt="BBBL — Private 2-Person Desktop Companion" width="100%" />
</p>

<p align="center">
  <img src="assets/branding/bbbl_logo.png" alt="BBBL App Icon" width="112" height="112" />
</p>

<h1 align="center">BBBL</h1>

<p align="center">
  <strong>Private, real-time 2-person Windows desktop messenger with voice messages, live presence, built-in Cloudflare Clean IP Scanner & proxy support (CF IP / SOCKS5 / HTTP), native game detection, and a SQLite Cloudflare Durable Objects relay — built 100% in pure Flutter (Dart).</strong>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/Platform-Windows%2010%2F11%20(x64)-111114?style=flat-square&labelColor=08080A" alt="Windows x64" />
  <img src="https://img.shields.io/badge/Client-100%25%20Pure%20Flutter%20(Dart)-18181D?style=flat-square&labelColor=08080A" alt="Flutter Dart" />
  <img src="https://img.shields.io/badge/Relay-Cloudflare%20Durable%20Objects%20SQLite-18181D?style=flat-square&labelColor=08080A" alt="Cloudflare SQLite DO" />
  <img src="https://img.shields.io/badge/Proxy-CF%20Clean%20IP%20%7C%20SOCKS5%20%7C%20HTTP-18181D?style=flat-square&labelColor=08080A" alt="Proxy Support" />
  <img src="https://img.shields.io/badge/Room%20Limit-Strict%202%20People-22C55E?style=flat-square&labelColor=08080A" alt="Strict 2-Person Limit" />
  <img src="https://img.shields.io/badge/Languages-English%20%2B%20%D9%81%D8%A7%D8%B1%D8%B3%DB%8C-FAFAFA?style=flat-square&labelColor=08080A" alt="Bilingual EN/FA" />
</p>

---

## Overview

**BBBL** is a ground-up, zero-WebView, **100% Pure Flutter (Dart)** desktop rebuild of private 2-person companion messaging. Designed with a crisp **Pure Monochrome Black & White** Discord-inspired interface, instant zero-latency clicks, and minimal animations, BBBL pairs a native Windows client (`BBBL.exe`) with a self-hosted **Cloudflare Workers + SQLite Durable Objects** relay that runs on the Cloudflare Free Tier with WebSocket Hibernation enabled.

## Key Features

| Capability | Implementation |
| :--- | :--- |
| **Pure Monochrome Desktop UI** | Discord-inspired Black & White interface with zero gradients, instant button response, custom frameless titlebar, and native Win32 system tray popover & optional desktop toast overlay. |
| **Voice Messages (Record & Play)** | Hold or tap to record voice notes directly in chat using native Win32 audio capture, with inline playback controls, duration tracking, and microphone selection/permission checks. |
| **Full Messenger Controls** | Reply to messages, edit sent messages, **1-way (Delete for Me) & 2-way (Delete for Everyone)** deletion, pin/unpin messages, quick emoji reactions, copy, search, photo sharing with lightbox zoom, and message download/export. |
| **Cloudflare Clean IP Scanner & Proxy Engine** | Built-in multi-threaded **Cloudflare Clean IP Scanner** (real TCP + TLS SNI + HTTP verification across all 14 official Cloudflare IPv4 ranges) plus **SOCKS5** & **HTTP CONNECT** proxy manager, live ping checks, system proxy mode, IPv6 toggle, and automatic failover. |
| **Strict 2-Person Private Rooms** | Server-side enforcement in `BbblRoom` Durable Object (`room_full` packet + WebSocket close code `4003` for any 3rd unique `user_id`). |
| **1-Click Deploy & Redeploy Worker** | Paste a Cloudflare API Token in **Settings -> Cloudflare Relay** to auto-detect Account ID & `workers.dev` subdomain, deploy or **Redeploy / Update Worker** in one click, and run live proxy-aware HTTP + WebSocket RTT health checks. |
| **Live SQLite Storage Meter** | Real-time `ctx.storage.sql.databaseSize` telemetry vs. the 5 GB free-tier quota, message/photo counts, and confirmation-gated **Clear Room History** (`DELETE` + `VACUUM`). |
| **Native Windows Win32 Game Detector** | Pure Dart FFI (`CreateToolhelp32Snapshot` / `Process32FirstW`) with zero console flashes, 70+ curated PC games, explicit launcher/overlay exclusions (`steam.exe`, `discord.exe`, `epicgameslauncher.exe`, etc.), and automatic status restore on exit. |
| **Offline-First Bilingual Typography** | Locally bundled `Inter` (400–700), `Vazirmatn` (Persian/Farsi 400–700), and `JetBrainsMono` (400/500/700) fonts across both Flutter UI and native Win32 overlays, with automatic per-bubble RTL/LTR direction detection. |
| **Synced Presence, Plans & Tray Control** | Synced profile avatars, read receipts, typing indicators, return countdowns, shared plans with due alerts, instant nudges, and clean minimize-to-tray / instant full-quit handling (Windows notifications OFF by default). |

---

## Architecture

```text
BBBL/
├── .github/workflows/release.yml   # Automated Windows release build, version sync & GitHub Release
├── assets/
│   ├── branding/                   # Monochrome app logo, tray icon & README hero banner
│   ├── fonts/                      # Offline Inter, Vazirmatn & JetBrainsMono (.ttf, 11 weights)
│   ├── games/                      # Local game icons & metadata
│   ├── icons/                      # Local 24x24 SVG icons
│   ├── relay/                      # Bundled worker.js & room_do.js for 1-click deploy & redeploy
│   └── sounds/                     # Local chime & notification audio assets
├── cloudflare-relay/               # Standalone Cloudflare Worker + SQLite Durable Object
│   ├── src/worker.js               # /health, /ws, /stats HTTP + WS router
│   ├── src/room_do.js              # BbblRoom SQLite Durable Object (Hibernation + 2-user lock)
│   ├── wrangler.toml               # Free-tier SQLite DO migration config
│   └── package.json
├── lib/
│   ├── main.dart & app.dart        # Desktop window setup, root MaterialApp, tray & overlay wiring
│   ├── core/                       # Constants, models, AppController, monochrome theme, RTL/media utils
│   ├── services/                   # WsService, ProxyService, CloudflareDeployer, GameDetector, Voice, NativeOverlay, Storage
│   ├── features/                   # PresenceSidebar, ChatPanel, ProxySettingsDialog, SchedulesDrawer, SettingsModal
│   └── widgets/                    # CustomTitleBar, CloseActionDialog, TrayPopover, BbblToast, StorageMeterCard, BbblButton
└── windows/                        # Native Windows C++ runner & Win32 GDI+ overlay (BBBL.exe)
```

---

## Quick Start

### 1. Download & Run
Download **`BBBL-vX.Y.Z-Setup-x64.exe`** from **GitHub Releases** and run the Inno Setup installer.

### 2. Deploy or Update Your Private Relay (Zero CLI Required)
1. Open **Settings -> Cloudflare Relay** inside BBBL.
2. Create a Cloudflare API Token using the **"Edit Cloudflare Workers"** template in the Cloudflare Dashboard.
3. Paste the token into BBBL and click **Deploy Relay Now** (or **Redeploy / Update Worker** whenever you want to push the latest bundled worker script).
4. BBBL automatically detects your Account ID and `*.workers.dev` subdomain, deploys the SQLite Durable Object Worker, and fills in your live `wss://bbbl-relay.<subdomain>.workers.dev/ws` endpoint.
5. Share that Relay URL and your **Room Code** (e.g. `BBBL-01`) with your partner.

### Optional: Manual CLI Deployment
```bash
cd cloudflare-relay
npm install
npx wrangler deploy
```

### Building Locally from Source
```bash
flutter pub get
flutter analyze
flutter build windows --release
```

---

## License

Copyright © 2026 **oryvexofficial / Muvixo** (`bbbl.ir`). **All Rights Reserved.** Unauthorized copying, modification, or redistribution of this codebase is strictly prohibited (see [`LICENSE`](LICENSE)). Bundled fonts (`Inter`, `Vazirmatn`, `JetBrainsMono`) remain under SIL OFL 1.1.
