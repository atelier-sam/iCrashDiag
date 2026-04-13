# iCrashDiag — Improvements Design Spec
**Date:** 2026-04-13  
**Scope:** App bug fixes + UX improvements + Website overhaul + R2 DMG hosting

---

## 1. Context

iCrashDiag is a native macOS SwiftUI app (v1.3.1) for iPhone repair technicians.  
The app is freemium: 10 logs free, Pro unlocks unlimited + exports.  
The website (`website/index.html`) is a single-page static HTML file hosted on Cloudflare Pages.

---

## 2. App Improvements (Swift)

### A1 — Fix `importNewFiles` free cap enforcement
**File:** `iCrashDiag/ViewModels/AppViewModel.swift:470-483`

**Problem:** `importNewFiles()` (called by the live folder watcher) appends new crash logs without calling `relockCrashes()`. If a free user has 8 logs and drops 5 more into the watched folder, all 13 become unlocked, bypassing the 10-file cap.

**Fix:** Call `relockCrashes()` after appending new files to `crashLogs`.

```swift
// After appending all new files:
relockCrashes()
```

This is a 1-line fix. The report computation in `importNewFiles` already uses all `crashLogs` (correct per our v1.3.1 design), so no change needed there.

---

### A2 — Session history: bulk delete + sort indicator
**File:** `iCrashDiag/Views/SidebarView.swift`

**Problem:** Sessions accumulate with no way to clear them in bulk. Sorting is fixed (most recent first, no toggle). With many sessions the sidebar becomes unwieldy.

**Changes:**
1. Add a "Clear All" button in the session history section header (only when `sessionHistory.count > 1`)
2. Add a `viewModel.clearAllSessions()` method that calls `historyStore.deleteAll()` + reloads
3. Sessions are already stored with `SessionHistoryStore` — add `deleteAll()` method there

**Session history section header becomes:**
```
History                    [Clear All]
```
"Clear All" shows a confirmation dialog before wiping.

---

### A3 — Paywall UX: tooltip on locked export buttons
**File:** `iCrashDiag/Views/ContentView.swift` + `OverviewView.swift`

**Problem:** Export menu items labeled "(Pro)" give no hover context. Users don't know why clicking them shows a paywall.

**Changes:**
- Add `.help("Requires iCrashDiag Pro")` on the Pro export menu items in `ContentView`
- Add `.help("Requires iCrashDiag Pro")` on the locked buttons in `OverviewView`
- In `CrashListView`, update the locked banner text to be more compelling:
  - Current: "X logs locked — Unlock Pro"  
  - New: "X more crashes analysed — unlock details with Pro"

---

### A4 — CLAUDE.md version state update
**File:** `CLAUDE.md`

Update the version table to reflect v1.3.1 / build 5:
```
CFBundleShortVersionString → 1.3.1
CFBundleVersion            → 5
Latest git tag             → v1.3.1
```

---

## 3. Website Improvements (HTML)

**File:** `website/index.html` (677 lines, static HTML + Tailwind CDN)

### W1 — Fix inaccurate numbers
**Problem:** Website claims "267 patterns" in two places (How It Works step 2, Pricing Pro features). Actual KB has **32 diagnostic patterns, 58 iPhone models, 21 hardware components**.

**Changes:**
- How It Works step 2: "267-pattern knowledge base" → "32 diagnostic patterns covering 58 iPhone models"
- Pricing Pro feature: "267-pattern knowledge base" → "32 diagnostic patterns · 58 iPhone models"
- Hero mock stats: Update "8 patterns" shown in the mockup if possible

### W2 — Add direct Download button + R2 hosting
**Problem:** Free tier CTA goes to GitHub releases page (looks dev-focused). No "Download" button in the hero section. There's no DMG file currently.

**Changes to website:**
- Hero section: Add secondary "Download Free" button alongside "Get Pro — $9.99"
- Free tier pricing card: Replace GitHub releases link with direct R2 download URL
- Download URL: `https://pub-{hash}.r2.dev/iCrashDiag-latest.dmg` (set up R2 bucket first)
- Add macOS badge near download button: "macOS 14+ · Apple Silicon · Free"

**New `make-dmg.sh` script:**
```bash
#!/bin/bash
# Creates a distributable DMG from the built .app bundle
# Usage: bash make-dmg.sh [release]
```
Uses `hdiutil` to create a DMG with the app bundle. Steps:
1. Run `make-app.sh release`
2. Create temp folder, copy `iCrashDiag.app` into it
3. `hdiutil create` → compressed DMG
4. Output: `build/iCrashDiag-{version}.dmg`

**New `upload-release.sh` script:**
```bash
# Uploads latest DMG to Cloudflare R2
# Usage: bash upload-release.sh
```
Uses `wrangler r2 object put` to upload the DMG with a versioned key + an alias `iCrashDiag-latest.dmg`.

### W3 — Add changelog section
**Problem:** No visible changelog on the website. Users and search engines don't know the app is actively maintained.

**Changes:**
- Add new section `#changelog` between Pricing and FAQ
- Show last 3 version entries from the app's Changelog (manually synced with `Changelog.swift`)
- Format: version badge + date + bullet list of changes
- Include v1.3.1, v1.3.0, v1.2.0

### W4 — Improve FAQ
**Problem:** FAQ missing common real questions. Two entries are weak (Gatekeeper warning, what is .ips).

**Add 3 new entries:**
1. "The app asks for Desktop folder access on launch" → Explain fixed in v1.3.1 (update the app)
2. "USB detection doesn't work" → libimobiledevice requirement, brew install
3. "Can I analyse logs from multiple iPhones at once?" → Yes, import multiple folders sequentially

**Update existing entries:**
- Gatekeeper warning → keep (still relevant)
- "What are .ips files?" → expand with path on iPhone via iTunes/iMazing

---

## 4. Infrastructure

### I1 — Cloudflare R2 bucket
**Account:** `7d79fd825ebb2a7e44ea967ae090464b` (already configured in `wrangler.toml`)

Create bucket `icrashdiag-downloads`:
```bash
wrangler r2 bucket create icrashdiag-downloads
```

Enable public access so the DMG URL is directly downloadable without auth.

**Wrangler config** (add to root `wrangler.toml`):
```toml
name = "icrashdiag-downloads"
account_id = "7d79fd825ebb2a7e44ea967ae090464b"

[[r2_buckets]]
binding = "DOWNLOADS"
bucket_name = "icrashdiag-downloads"
```

### I2 — DMG build + upload scripts
**`make-dmg.sh`** (new file at repo root):
- Builds release binary via `make-app.sh release`
- Creates a DMG using `hdiutil create -volname "iCrashDiag" -srcfolder ...`
- Output: `build/iCrashDiag-VERSION.dmg`

**`upload-release.sh`** (new file at repo root):
- Reads version from `iCrashDiag/Resources/Info.plist`
- Uploads versioned DMG: `wrangler r2 object put icrashdiag-downloads/iCrashDiag-VERSION.dmg`
- Uploads alias: `wrangler r2 object put icrashdiag-downloads/iCrashDiag-latest.dmg`
- Prints the public URL

---

## 5. File Ownership (for parallel agent implementation)

| Agent | Files |
|-------|-------|
| **Agent App-Fixes** | `AppViewModel.swift`, `SidebarView.swift`, `ContentView.swift`, `OverviewView.swift`, `CrashListView.swift`, `SessionHistoryStore.swift`, `CLAUDE.md` |
| **Agent Website** | `website/index.html` |
| **Agent Infra** | `make-dmg.sh` (new), `upload-release.sh` (new), `wrangler.toml` (new at root) |

No file overlap — agents can run in parallel after R2 bucket is created (I1).

---

## 6. Out of Scope

- Expanding the knowledge base patterns (content work, separate task)
- App Store / Notarization (requires paid Apple Developer account)
- Multi-device license (license worker change, separate task)
- Dark/light website theme toggle
