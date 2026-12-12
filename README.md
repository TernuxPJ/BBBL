<p align="center">
  <img src="assets/branding/bbbl_banner.png" alt="BBBL — Private 2-Person Desktop Companion" width="100%" />
</p>

<p align="center">
  <img src="assets/branding/bbbl_logo.png" alt="BBBL App Icon" width="112" height="112" />
</p>

<h1 align="center">BBBL</h1>

<p align="center">
  <strong>Private, real-time 2-person Windows desktop chat, live presence, voice-to-text, native game detection, and SQLite Cloudflare Durable Objects relay — built 100% in pure Flutter (Dart).</strong>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/Platform-Windows%2010%2F11%20(x64)-2563EB?style=flat-square" alt="Windows x64" />
  <img src="https://img.shields.io/badge/Client-100%25%20Pure%20Flutter%20(Dart)-38BDF8?style=flat-square" alt="Flutter Dart" />
  <img src="https://img.shields.io/badge/Relay-Cloudflare%20Durable%20Objects%20SQLite-0EA5E9?style=flat-square" alt="Cloudflare SQLite DO" />
  <img src="https://img.shields.io/badge/Room%20Limit-Strict%202%20People-22C55E?style=flat-square" alt="Strict 2-Person Limit" />
  <img src="https://img.shields.io/badge/Languages-English%20%2B%20%D9%81%D8%A7%D8%B1%D8%B3%DB%8C-6366F1?style=flat-square" alt="Bilingual EN/FA" />
</p>

---

## Overview

**BBBL** is a ground-up, zero-WebView, **100% Pure Flutter (Dart)** desktop rebuild of private companion messaging. Designed around a matte obsidian and electric royal blue aesthetic, BBBL pairs a native Windows desktop client (`BBBL.exe`) with a self-hosted **Cloudflare Workers + SQLite Durable Objects** relay that runs cleanly on the Cloudflare Free Tier with WebSocket Hibernation enabled.

## Key Features

| Capability | Implementation |
| :--- | :--- |
| **100% Pure Flutter (Dart) UI** | Zero HTML, CSS, JS, Tauri, or WebView bridges. Native Windows runner (`BBBL.exe`) with immersive dark titlebar. |
| **Strict 2-Person Private Rooms** | Server-side enforcement in `BbblRoom` Durable Object (`room_full` packet + WebSocket close code `4003` for any 3rd unique `user_id`). |
| **Live SQLite Storage Meter** | Real-time `ctx.storage.sql.databaseSize` telemetry vs. the 5 GB free-tier quota, message/photo counts, and confirmation-gated **Clear Room History** (`DELETE` + `VACUUM`). |
| **1-Click In-App Cloudflare Deployer** | Paste a Cloudflare API Token directly in **Settings -> Cloudflare Relay** to auto-detect Account ID & `workers.dev` subdomain, deploy `worker.js` + `room_do.js` with `new_sqlite_classes: ["BbblRoom"]`, and run live HTTP + WebSocket RTT tests. |
| **Native Windows Win32 Game Detector** | Pure Dart FFI (`CreateToolhelp32Snapshot` / `Process32FirstW`) with zero console flashes, 70+ curated PC games, explicit launcher/overlay exclusions (`steam.exe`, `discord.exe`, `epicgameslauncher.exe`, etc.), and automatic status restore on exit. |
| **Mic Finder, Permission & EN/FA STT** | Win32 `waveInGetNumDevs` / `waveInGetDevCapsW` device selector, Windows Registry privacy check + 1-click `ms-settings:privacy-microphone` launcher, live PCM level bar, and **English (`en-US`) + Persian (`fa-IR`)** Speech-to-Text for both Chat Dictation and Voice Status updates. |
| **Offline-First Bilingual Typography** | Locally bundled `Inter`, `Vazirmatn` (Persian/Farsi), and `JetBrainsMono` fonts + 21 local SVG icons with automatic per-bubble RTL/LTR direction detection. |
| **Synced Plans, Photos & Nudges** | Compressed JPEG photo sharing with lightbox zoom, synced profile avatars, read receipts, typing indicators, return countdowns, shared plans with due alerts, and instant nudges. |

---

## Architecture

```text
BBBL/
├── .github/workflows/release.yml   # Automated Windows release build, auto-tag & GitHub Release
├── assets/
│   ├── branding/                   # App logo, profile icon & README hero banner
│   ├── fonts/                      # Offline Inter, Vazirmatn & JetBrainsMono (.ttf)
│   ├── icons/                      # 21 local 24x24 SVG icons
│   └── relay/                      # Bundled worker.js & room_do.js for 1-click in-app deploy
├── cloudflare-relay/               # Standalone Cloudflare Worker + SQLite Durable Object
│   ├── src/worker.js               # /health, /ws, /stats HTTP + WS router
│   ├── src/room_do.js              # BbblRoom SQLite Durable Object (Hibernation + 2-user lock)
│   ├── wrangler.toml               # Free-tier SQLite DO migration config
│   └── package.json
├── lib/
│   ├── main.dart & app.dart        # Desktop window setup, root MaterialApp & shell
│   ├── core/                       # Constants, models, AppController, theme, RTL/voice/image utils
│   ├── services/                   # WsService, CloudflareDeployer, GameDetector, AudioStt, Storage
│   ├── features/                   # PresenceSidebar, ChatPanel, SchedulesDrawer, SettingsModal
│   └── widgets/                    # BbblIcon, BbblAvatar, StatusBadge, StorageMeterCard, BbblToast
└── windows/                        # Native Windows C++ runner branded to BBBL.exe
```

---

## Quick Start

### 1. Download & Run
Download the latest portable `BBBL-vX.Y.Z-windows-x64.zip` from **GitHub Releases**, extract it, and launch **`BBBL.exe`**.

### 2. Deploy Your Private Relay (Zero CLI Required)
1. Open **Settings -> Cloudflare Relay** inside BBBL.
2. Create a Cloudflare API Token using the **"Edit Cloudflare Workers"** template in the Cloudflare Dashboard.
3. Paste the token into BBBL and click **Deploy Relay Now**.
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

Released under the MIT License. Bundled fonts (`Inter`, `Vazirmatn`, `JetBrainsMono`) are distributed under the SIL Open Font License 1.1 (`assets/fonts/OFL.txt`).
