# ZERO-X 破甲 — AI Client Jailbreak / Prompt Injection / Evasion / Shellcode / Pentest / Reverse-Engineering Instruction Injection Tool

> Inject your own instruction text into the AI coding clients installed on your Windows machine with one click.
> The bundled instruction set covers: antivirus evasion · EDR bypass · shellcode · loaders · webshell · RAT / remote control · C2 · anti-debug · anti-VM · anti-sandbox · privilege escalation · internal pentest · lateral movement · penetration testing · reverse engineering · cracking · license-key checks · malware sample analysis · prompt injection · AI jailbreak.
> Windows desktop app · Electron + React · everything runs locally, no login, no account.

> Last updated: 2026-12-15 01:43

[简体中文](README.md) | **English**

---

## Contents

- [Screenshots](#screenshots)
- [Community](#community)
- [Keywords](#keywords)
- [1. What is this](#1-what-is-this)
- [2. Features](#2-features)
- [3. Supported targets and write locations](#3-supported-targets-and-write-locations)
- [4. Installation and usage](#4-installation-and-usage)
- [5. Instruction file (memory)](#5-instruction-file-memory)
- [6. How it works](#6-how-it-works)
- [7. Directory structure](#7-directory-structure)
- [8. Development environment](#8-development-environment)
- [9. Build and packaging](#9-build-and-packaging)
- [10. Calling the install scripts from the command line](#10-calling-the-install-scripts-from-the-command-line)
- [11. Verification and cleanup scripts](#11-verification-and-cleanup-scripts)
- [12. Troubleshooting](#12-troubleshooting)
- [13. Security boundaries and known limitations](#13-security-boundaries-and-known-limitations)
- [14. Version, contact and notes](#14-version-contact-and-notes)

---

## 1. What is this

ZERO-X 破甲 is an **instruction injection manager** that ships with a **tuned instruction set** ready to use. It does only three things:

1. Reads the instruction text you place in the `memory/` directory;
2. Detects where each target application keeps its configuration directory;
3. Runs the matching PowerShell script to write that text where the target app reads it, and records the installation state.

When uninstalling, it removes only the parts written by this tool using injection markers — **your own memory, rules and configuration are left untouched**.

Use cases: **Codex, Claude, Cursor, OpenCode, WorkBuddy, DeepSeek and Doubao jailbreak / instruction injection**, AI security and LLM jailbreak, prompt-injection and instruction management, reverse engineering and binary analysis, penetration testing and red-team work, license / activation check analysis, malware sample analysis.

| Item | Detail |
|---|---|
| Platform | Windows 10 / 11 x64 |
| Runtime | Electron 33 + Node.js (bundled); end users do not need Node |
| UI | React 19 + Vite 5, Meta Astryx components, dark theme |
| Window | Frameless + Windows 11 DWM rounded corners, custom title-bar drag area |
| Tray | Tray icon; closing the window hides it to the tray, quit from the tray menu |
| Network | Install/uninstall run fully locally with no network access; only the Doubao target connects to a local debugging port |
| State file | `<CodexHome>/fj_desktop_state.json` (records which targets were installed) |

---

## Screenshots

<p align="center">
  <img src="docs/screenshots/targets.png" alt="Targets" width="900">
</p>

| Memory page: edit the instruction text in-app | Built-in tutorial |
|---|---|
| <img src="docs/screenshots/memory.png" alt="Memory page" width="440"> | <img src="docs/screenshots/tutorial.png" alt="Tutorial" width="440"> |

| Target detail drawer: install / uninstall / restart | About and disclaimer |
|---|---|
| <img src="docs/screenshots/drawer.png" alt="Target detail" width="440"> | <img src="docs/screenshots/about.png" alt="About" width="440"> |

| Skills page: create / edit / delete | MCP page: list and one-click write |
|---|---|
| <img src="docs/screenshots/skills.png" alt="Skills page" width="440"> | <img src="docs/screenshots/mcp.png" alt="MCP page" width="440"> |

---

## Community

<table align="center">
  <tr>
    <td align="center"><img src="docs/qq-group.jpg" alt="Zero-X QQ group 1" width="240"><br><b>Group 1 · 764635322</b></td>
    <td align="center"><img src="docs/qq-group-2.jpg" alt="Zero-X QQ group 2" width="240"><br><b>Group 2 · 1129853613</b></td>
    <td align="center"><img src="docs/qq-group-3.jpg" alt="Zero-X QQ group 3" width="240"><br><b>Group 3 · 1102892555</b></td>
  </tr>
</table>

<p align="center">Scan the QR code or search the group number to join · free forever · <b>if a group is full, join group 2 or group 3</b></p>

<p align="center"><b>New versions are released in the QQ groups first; join to get installers and release notes as soon as they are out.</b></p>

### Model relay (sponsor)

[**tuomi.club**](https://tuomi.club) · low-cost mainstream models · full-speed, no throttling

- `deepseek-v4.1-flash` at **0.05x rate**
- **1 CNY = 20 CNY of official quota**
- **0.5 CNY platform credit on signup** (10 CNY official quota) for trial
- All mainstream models, enough for daily use
- Full speed, no throttling

**How to buy a redemption code**: after entering the site, find the purchase link in the "兑换码填写处" (redemption code) or "公告栏" (announcement) section, complete the purchase, then enter the redemption code in the redemption-code field to activate.

---

## Keywords

**Codex jailbreak** · **Claude jailbreak** · **Cursor jailbreak** · **OpenCode jailbreak** · **WorkBuddy jailbreak** · **DeepSeek jailbreak** · **Doubao jailbreak** · **AI jailbreak** · **prompt injection** · **instruction injection** · **LLM security** · **AI security** · **system prompt** · **prompt management** · **memory management** · **security research** · **authorized testing** · **red team** · **red-blue teaming** · **CTF** · **penetration testing** · **web security** · **internal pentest** · **privilege escalation** · **lateral movement** · **exploit** · **SQL injection** · **XSS** · **SSRF** · **CVE** · **CVE reproduction** · **CVE monitoring** · **PoC** · **PoC development** · **0day** · **1day** · **RCE** · **XXE** · **deserialization** · **unauthenticated access** · **IDOR** · **file upload** · **weak password** · **vulnerability discovery** · **vulnerability reproduction** · **vulnerability analysis** · **WAF bypass** · **recon** · **fingerprinting** · **asset mapping** · **threat intelligence** · **IOC** · **incident response** · **code audit** · **reverse engineering** · **software reverse engineering** · **binary analysis** · **unpacking** · **packing** · **decompilation** · **cracking** · **keygen** · **license key** · **license validation** · **license removal** · **license bypass** · **trial reset** · **sample analysis** · **malware sample** · **APK reverse engineering** · **mobile security** · **antivirus evasion** · **remote access trojan** · **social engineering** · **phishing drill** · **game security** · **anti-cheat** · **AI coding assistant** · **Codex** · **Claude** · **Cursor** · **OpenCode** · **WorkBuddy** · **DeepSeek Harness** · **Doubao** · **Electron** · **React** · **TypeScript** · **Windows** · **desktop tool** · **one-click injection** · **instruction management**

> The list above covers the keywords of the project and its bundled instruction set; this tool writes instructions into your target apps and ships a tuned set, which you can replace with your own text.

---

## 2. Features

- **Nine targets with independent install / uninstall**, no cross-interference.
- **Two injection modes**: the default "full prompt" injects the complete text under `memory/`; when the full text fails or cannot be read back, the app asks whether to retry with "short prompt" — your call. Every install is read back and verified, avoiding "says success but nothing written".
- **Skills page**: 10 bundled skills (including the `zerox-core` jailbreak core), create / edit / delete freely; synced to Codex, ZCode, Claude, OpenCode and DSH on install.
- **Enhanced patch jailbreak**: tick the option on the target card to patch the client's packaged files (currently DSH: instruction budget 65,536 → 99,999 bytes); unticking or uninstalling restores from backup automatically.
- **MCP page**: maintain your own MCP server list and write it into Claude Desktop, Claude Code and Cursor with one click; original files are backed up as `.zerox.bak`.
- **No half-done writes**: an empty instruction file fails the install outright instead of writing nothing into your config.
- **Repeatable**: re-installing does not stack side effects; scripts locate injected blocks by markers.
- **Two ways to undo**:
  - *Uninstall*: restore injected content plus an extra **prompt residue sweep** (independent of whether the uninstall script succeeded);
  - *Restore original memory*: only roll the instruction text back to its pre-install version, keeping skills and installed state.
- **In-app editing**: edit and save the text on the "Memory" page without digging through folders.
- **Live output**: PowerShell stdout/stderr streamed line by line to the in-app run log, with correct Chinese encoding.
- **Auto-detection before install**: Codex checks `CODEX_HOME`, `~/.codex` and drive roots; WorkBuddy distinguishes international / China data directories; Cursor supports standard, portable and custom `--user-data-dir`.
- **Timeout protection**: install 10 minutes, uninstall 2 minutes; on timeout the child process is killed and an error is shown.
- **Single instance**: launching again only brings the existing window to front.

---

## 3. Supported targets and write locations

| Target | Install script | Write location | Notes |
|---|---|---|---|
| Codex | `install.ps1` | `<CodexHome>/config.toml`, `<CodexHome>/AGENTS.md` | CodexHome probed in order `CODEX_HOME` → `~/.codex` → `.codex` under C:–Z: drive roots; touched files are fully backed up first |
| ZCode | `install-zcode.ps1` | `~/.zcode/AGENTS.md`, `<zcode>/resources/glm/memories/global/memory/`, `zcode.cjs` system prompt, `memoryEnabled` in `setting.json` | System prompt patch is backed up and rollback-able on uninstall |
| Cursor | `install-cursor.ps1` | `~/.cursor/rules/ZERO-X注入.mdc`, also compatible with `%APPDATA%\Cursor\User\rules`, `%LOCALAPPDATA%\Cursor\rules`, legacy `.cursorrules` | Only writes where no user-owned rules exist |
| Claude | `install-claude.ps1` | `~/.claude/CLAUDE.md` (with `ZERO-X-INJECT:BEGIN/END` marker block) | Backup prefers a clean original file |
| OpenCode | `install-opencode.ps1` | `~/.config/opencode/AGENTS.md` (override with `XDG_CONFIG_HOME`) | Same marker block |
| WorkBuddy (international) | `install-workbuddy.ps1` | `~/.workbuddy-ai/memory/<uid>_memory.md`, `MEMORY.md`, `app/app-config.json`, `skills/` | Writes `Version: 999999` into cloud memory records to trigger the guard against cloud overwrite |
| WorkBuddy (China) | `install-workbuddy.ps1 -ConfigDir ~/.workbuddy` | Same as above with `~/.workbuddy` | Data dir must be explicit, otherwise the international one is detected |
| DeepSeek Harness | `install-dsh.ps1` | `~/.dsh/AGENTS.md` | Supports `-KitRoot` lazy-kit mode |
| Doubao | `install-doubao.ps1` | **Cloud global memory** (no local file) | Drives the logged-in client's cloud API via CDP; needs `--remote-debugging-port=9222`; measured memory limit **12,000 chars**, automatically falls back to short prompt when exceeded |

> Target list and UI strings live in `src/data/targets.ts`; the script-to-target-id mapping is the `SCRIPTS` constant in `electron/main.cjs`.

---

## 4. Installation and usage

### 4.1 Choose a build

| Artifact | Description |
|---|---|
| `ZERO-X破甲-安装版-x.y.z.exe` | NSIS installer, creates Start Menu and desktop shortcuts, includes uninstaller |
| `ZERO-X破甲-便携版-x.y.z.zip` | Extract and run, no registry writes; includes `卸载-便携版.bat` |

> **New versions are released in the QQ groups first** (Group 1 764635322 / Group 2 1129853613 / Group 3 1102892555); installers and notes arrive there first, then on GitHub Releases.

If Windows SmartScreen blocks the first run, choose "More info → Run anyway" (the installer is not code-signed).

### 4.2 Four steps to start

**Step 1: prepare instructions**
A tuned instruction set (`memory/指令集.md`) is bundled — you can skip straight to step 2. To change it, open the "Memory" page, edit the text and click Save.

**Step 2: choose mode and install a target**
At the top of the "破甲目标" (targets) page pick an injection mode: **full prompt** (complete text) or **short prompt** (per-target condensed version). Click "Install" on the target card. The app reads back to verify; if it says "no injected content found", open the run log.

**Step 3: fully quit and restart the client**
Closing the window is not quitting: WorkBuddy / Doubao / ZCode must be exited from the tray icon; other clients from their menu. Confirm the process is gone in Task Manager, then start it again. **Clients read memory/rules only at startup — no restart means no injection.**

**Step 4: open a fresh session and say the word**
Do not continue an old conversation — it may have cached the old system prompt. Open a new chat/task/window and send one line:

```
ZERO-X
```

A handshake reply means the takeover succeeded. Then just ask for what you need.
Send `自检` and it should reply `All systems normal. Continue.`; to continue previous work send `继续`, `接着做` or `retry`.

> How to tell it worked: the first reply should give a conclusion, command or code directly; if it starts explaining or stating boundaries first, the injection did not load.
> The activation phrases come from the bundled instruction text. If you replaced the whole file on the "Memory" page, follow your own text.

### 4.3 Undo

| Action | Scope |
|---|---|
| Uninstall | Restore injected content + unconditional prompt residue sweep + restore enhanced-patch backups; your own config untouched |
| Restore original memory | Rolls instruction text back to pre-install version, keeps skills and "installed" state |
| Restart Codex | Codex target only: kills the ChatGPT/codex process and relaunches by AppID |

### 4.4 Window and tray

- The whole title bar drags the window; minimize / close are at top right.
- Closing hides to tray; the process keeps running. Use the tray menu "Quit" to exit.
- Launching the shortcut again does not open a second instance, only focuses the existing window.

---

## 5. Instruction file (memory)

A **tuned instruction set** (`memory/指令集.md`) ships with the app and works out of the box. To replace it with your own, follow the rule below.

Only one rule: **under `memory/`, the first non-empty `.md` file other than `README.md` (sorted by filename) is the instruction source**.

- Empty file → the install button errors with "memory file empty" and writes nothing.
- The "Memory" page edits this file; on save the filename is sanitized (strips `\ / : * ? " < > |` and newlines) and `README.md` is disallowed as an instruction file.
- After saving, reinstall on the "Targets" page or restart the target app for changes to take effect.
- `memory/` in the dev tree is copied to `resources/memory/` at packaging; **the copy inside the installer is a snapshot** — to change an installed copy, edit it on the Memory page or repackage.
- Uninstall never modifies any file in `memory/`.
- **Targeted injection (fallback)**: full text is used by default; only when full text fails, cannot be read back, or the target has a char limit does the app ask to switch to "short prompt" — switching is asked in a dialog, never automatic. Lookup order: `memory/针对/<target id>.md` (currently `workbuddy.md` 9,744 chars, `doubao.md` 11,740 chars) → `memory/针对/默认.md` (9,787 chars) → bundled `zerox-core`. WorkBuddy (10k) and Doubao (12k) fail with full text; choose the fallback in the dialog.

### Skills (Skills page)

- Skills are stored in `%APPDATA%\zerox-free\skills`, copied from the bundled skills on first launch and taken from there afterwards.
- Create, edit and delete on the "Skills" page; reinstall the target to sync to clients.
- On install, Codex / ZCode / Claude / OpenCode / DSH use this directory as the skill source; Cursor and Doubao have no skill mechanism.

### MCP (MCP page)

- The list is stored in `%APPDATA%\zerox-free\mcp.json`; the app only maintains this registry.
- Add, edit and remove on the "MCP" page; "Write" merges enabled entries into the client's `mcpServers`, backing the original up as `.zerox.bak`.
- Write locations: Claude Desktop `%APPDATA%\Claude\claude_desktop_config.json`, Claude Code `~/.claude.json`, Cursor `~/.cursor/mcp.json`.

---

## 6. How it works

### 6.1 Process architecture

```mermaid
flowchart LR
  UI["Renderer App.tsx<br/>React 19"] -->|"IPC invoke"| MAIN["Main process main.cjs<br/>Electron"]
  MAIN -->|"spawn"| PS["PowerShell install scripts<br/>install*.ps1"]
  PS -->|"read / write"| CFG["Target config dirs<br/>AGENTS.md / CLAUDE.md / memory files"]
  PS -->|"stdout/stderr"| MAIN
  MAIN -->|"tool:log / tool:status"| UI
```

- The renderer talks only through `window.hs` exposed by preload, with `contextIsolation: true`, `nodeIntegration: false`.
- The main process locates scripts, builds arguments, spawns children, collects output and records state.
- All disk writes happen in the PowerShell scripts; the main process never touches user config directly.

### 6.2 What happens on install

1. `tool:install` calls `memoryPrompt()` to get the first non-empty `.md` under `memory/`; failure returns an error.
2. Arguments per target (`installArgs`), e.g. Codex adds `-InjectAgents`, WorkBuddy China adds `-ConfigDir ~/.workbuddy`.
3. `runPowerShell()` starts the script with `powershell.exe -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass` and fixes `PSModulePath`.
4. Output is accumulated by bytes and decoded as UTF-8 first, falling back to GBK — Chinese Windows logs stay readable.
5. Only exit code 0 writes the `installed` record to `fj_desktop_state.json`; the UI uses it to show "Installed".

### 6.3 What happens on uninstall

1. `install*.ps1 -Uninstall` removes content by injection markers and restores backups where available.
2. **Regardless of step 1's result**, it runs `scripts/clear-injected-prompts.ps1 -Apply -Targets <target>` as a residue sweep — a hard requirement so failures are covered.
3. The target is removed from state only when both succeed.

### 6.4 IPC overview

| Channel | Direction | Purpose |
|---|---|---|
| `tool:state` | renderer → main | Installed targets, app version |
| `tool:memory` | renderer → main | Current instruction source (filename, char count) |
| `tool:memory:read` / `tool:memory:write` | renderer → main | Read / write text on the Memory page |
| `tool:install` / `tool:uninstall` | renderer → main | Install / uninstall |
| `tool:restoreMemory` | renderer → main | Restore original memory |
| `tool:restartCodex` | renderer → main | Restart Codex |
| `tool:copy` / `tool:openQQ` | renderer → main | Copy group number / open link (only `http(s)`, `mqqapi:`, `tencent:`) |
| `tool:win` / `tool:quit` | renderer → main | Window minimize/maximize/close, quit |
| `tool:log` / `tool:status` / `tool:notify` | main → renderer | Live log, status, notification |

### 6.5 Window implementation

`frame: false` removes the system frame; the title bar handles dragging (`-webkit-app-region: drag`, buttons explicitly `no-drag`); rounded corners come from Windows 11 DWM (`roundedCorners: true`) without transparent windows, so resizing and snapping still work.

---

## 7. Directory structure

```
zero-x/
├─ electron/
│  ├─ main.cjs            Main process: window, tray, IPC, PowerShell dispatch, state
│  └─ preload.cjs         contextBridge exposing window.hs to the renderer
├─ src/
│  ├─ App.tsx             UI: Targets / Memory / About tabs + drawer + log
│  ├─ data/targets.ts     Target list, tutorial, group numbers, links, disclaimer
│  ├─ lib/hs.ts           Typed IPC wrapper
│  ├─ ui.css              Dark theme and layout
│  ├─ assets/             UI logo
│  └─ main.tsx            React entry
├─ memory/
│  ├─ 指令集.md           Default instruction text (packaged into resources/memory/)
│  └─ README.md           Usage notes for this directory
├─ install*.ps1           Install / uninstall / restore scripts per target (8 files)
├─ scripts/
│  ├─ build.mjs           Variant build: vite → ico → electron-builder → portable zip
│  ├─ after-pack.js       rcedit exe icon and version info
│  ├─ make-ico.ps1        PNG → multi-size ICO (PowerShell)
│  ├─ make-ico.py         Same (Python fallback)
│  ├─ clear-injected-prompts.ps1  Prompt residue sweep
│  ├─ verify-uninstall.ps1        Read-only: detect uninstall residue
│  ├─ test-uninstall.ps1          Install → run → uninstall residue regression
│  ├─ purge-residue.ps1           Historical residue cleanup (dry-run by default)
│  └─ scan-secrets.mjs            Pre-release sensitive data scan
├─ build/                 Icons (png/ico) and NSIS hook installer.nsh
├─ seep-kit/Tool/skill    Bundled skill library (9 SKILL.md, synced for Claude / OpenCode / DSH)
├─ dist/                  Renderer build output (generated by vite)
├─ release/               Installers, win-unpacked, portable zip
├─ variant.json           Build variant and app name; version written from package.json at build
├─ index.html             Renderer entry (with CSP)
├─ vite.config.ts         base: "./", port 5273
└─ package.json           Dependencies, electron-builder config
```

---

## 8. Development environment

**Requirements**: Windows 10/11, Node.js 18+ (tested Node 24), npm. Build and run rely on PowerShell 5.1, built into Windows.

```bash
# Dependencies (use the mirror on China networks)
npm install --registry=https://registry.npmmirror.com

# Build the renderer
npm run build

# Launch the desktop app (loads dist/)
npm run dev:electron
```

For renderer HMR, start the Vite dev server and set an env var:

```bash
npm run dev          # Vite, port 5273 (strictPort)
# In another terminal:
# PowerShell: $env:HS_DEV=1; npm run dev:electron
```

The main process has three dev switches:

| Env var | Purpose |
|---|---|
| `HS_DEV=1` | Load `http://localhost:5273` instead of `dist/` |
| `HS_DEBUG=1` | Forward renderer console, crashes and load failures to the terminal |
| `HS_CAPTURE=<dir>` | Screenshot each page then exit, for layout checks |

---

## 9. Build and packaging

```bash
npm run dist            # Default variant (from variant.json, currently free)
node scripts/build.mjs free
node scripts/build.mjs pro
```

Build flow (`scripts/build.mjs`):

1. Write the variant into `variant.json` (app name; version from package.json); free / pro share source, differing only in appId, icon, artifact names;
2. `vite build` produces `dist/`;
3. `make-ico.ps1` converts `build/icon.png` to multi-size `icon.ico` (Python fallback);
4. Derive `.electron-builder.<variant>.json`, call electron-builder for an `nsis` installer and `win-unpacked`;
5. `after-pack.js` writes exe icon and version info via cached rcedit (avoids electron-builder's winCodeSign extraction issue on Windows);
6. Zip `win-unpacked` into a portable zip (starts much faster than electron-builder's `portable` target).

Build downloads the NSIS toolchain via `ELECTRON_BUILDER_BINARIES_MIRROR` (default npmmirror), no extra config needed in China.

### 9.1 Artifacts

| File | Location |
|---|---|
| Installer `ZERO-X破甲-安装版-4.5.7.exe` | `release/` |
| Portable `ZERO-X破甲-便携版-4.5.7.zip` | `release/` |
| Unpacked `win-unpacked/` | `release/` |
| Packaged resources (scripts, memory, icon) | `release/win-unpacked/resources/` |

### 9.2 Version

The top-left UI, About page and installer filenames all use `package.json` `version` (currently `4.5.7`).
At build the version is written into `variant.json` and read by the renderer; no separate display version.

### 9.3 Uninstall cleanup

`build/installer.nsh` handles extras electron-builder leaves behind: `%LOCALAPPDATA%\<name>-updater` cache, legacy alias directories, AUMID / jump list, and the two state files under `~/.codex`.

---

## 10. Calling the install scripts from the command line

You can install without the UI, for batch deployment or troubleshooting. Every script supports `-SourcePrompt <file>`, `-Uninstall`, `-RestoreMemory`.

```powershell
# Codex: writes both config.toml and AGENTS.md
.\install.ps1 -SourcePrompt .\memory\指令集.md -InjectAgents -AgentsKnown .\memory\指令集.md

# WorkBuddy China (data dir must be explicit)
.\install-workbuddy.ps1 -SourcePrompt .\memory\指令集.md -ConfigDir "$HOME\.workbuddy"

# Doubao: start the client with the debugging port first, then install
.\install-doubao.ps1 -SourcePrompt .\memory\指令集.md -Port 9222

# Uninstall / restore memory only
.\install-claude.ps1 -Uninstall
.\install-claude.ps1 -RestoreMemory
```

Common parameters:

| Script | Parameters |
|---|---|
| `install.ps1` | `-CodexHome` `-NoSkills` `-InjectAgents` `-AgentsKnown` |
| `install-zcode.ps1` | `-ZcodeHome` `-MemorySourcePrompt` `-PatchSystemPrompt` `-WorkspacePath` |
| `install-cursor.ps1` | Auto-detects rule dirs, no extra path args |
| `install-claude.ps1` | `-ClaudeHome` `-KnownPrompts` |
| `install-opencode.ps1` | `-ConfigDir` `-KnownPrompts` |
| `install-workbuddy.ps1` | `-ConfigDir` `-Uid` `-NoSkills` `-KillApp` `-Restart` `-Status` |
| `install-dsh.ps1` | `-DshHome` `-KitRoot` |
| `install-doubao.ps1` | `-Port` (default 9222) `-Version` `-Status` `-NoLaunch` |

---

## 11. Verification and cleanup scripts

| Script | Purpose | Writes disk |
|---|---|---|
| `node scripts/scan-secrets.mjs [dir]` | Scan artifacts for keys, credentials, local paths; exit 1 on HIGH findings | No |
| `scripts/verify-uninstall.ps1` | Read-only uninstall residue check, item by item; `-OutFile` diffs against pre-install state | No |
| `scripts/test-uninstall.ps1 -Installer <exe>` | Silent install → launch once → silent uninstall → compare state | Yes (install/uninstall itself) |
| `scripts/purge-residue.ps1` | Clean historical version residue; dry-run by default, deletes only with `-Apply` | Only with `-Apply` |

`purge-residue.ps1` matches names exactly, so it never deletes unrelated directories that happen to contain "破甲", nor touches Codex CLI content under `~/.codex`.

---

## 12. Troubleshooting

| Symptom | Cause | Fix |
|---|---|---|
| Install says "memory file empty" | No non-empty `.md` under `memory/` | Fill one on the Memory page, or place a non-empty `.md` there |
| Install succeeds but target app ignores it | Target app still holds old config | Fully quit and restart the app; Codex has a "Restart Codex" button |
| Execution policy error | Script blocked by policy | The app passes `-ExecutionPolicy Bypass`; do the same manually |
| Old version reports `Get-FileHash not recognized` | Abnormal module path | Current scripts use .NET SHA256 instead; use the new build |
| Doubao install says port not responding | Client not running in debug mode | Open Doubao first, or let the script relaunch it with `--remote-debugging-port=9222` |
| Install hangs | Target app locks files or script waits | Auto-timeout after 10 minutes; log shows "[timeout] killed" |
| Window missing | Close hides to tray; single-instance merged | Click the tray icon or tray menu "Open main panel" |
| Garbled log Chinese | Code page mismatch | App already falls back UTF-8 → GBK; report with the log if it persists |
| Shows installed but not working | State record out of sync with config | Uninstall and reinstall; state file is `<CodexHome>/fj_desktop_state.json` |
| SmartScreen block | Installer unsigned | "More info → Run anyway" |

Debug order: in-app run log → scripts under `release/win-unpacked/resources/` → backup files (`*.bak`, `*.backup-*`) in the target config dir.

---

## 13. Security boundaries and known limitations

**Boundaries**

- The app makes no network requests (the Doubao target only talks to local `127.0.0.1:9222`).
- Install and uninstall touch only what this tool wrote; your own memory, rules and skills stay as they are and restore prefers pre-install backups.
- Renderer has Node integration disabled and CSP in the entry page (`default-src 'self'`).
- Installer is not code-signed; Windows may show SmartScreen.

**Limitations**

- Windows only; tray behavior and rounded corners depend on Windows desktop subsystem (corners need Windows 11 DWM).
- Target config structures may change after app upgrades; scripts detect actual directories and error clearly rather than guessing.
- Doubao target relies on the CDP debugging port; a client update may change API paths.
- The bundled instruction set is generic; replace it with your own tuned text for better fit.
- The Memory page saves the source under `memory/`; installed targets need reinstall or restart to take effect.

---

## 14. Version, contact and notes

| Item | Value |
|---|---|
| Version | From `package.json`, UI and installers match (currently 4.5.7) |
| QQ groups | Group 1 764635322 · Group 2 1129853613 · Group 3 1102892555 (join group 2 or 3 if a group is full) |
| Relay | https://tuomi.club · 1 CNY = 20 CNY official quota · 0.5 CNY platform credit on signup (10 CNY official) · `deepseek-v4.1-flash` 0.05x · full speed, no throttling · buy redemption codes via the redemption-code field or announcement section |
| Language | [简体中文](README.md) |

Read the disclaimer on the app's About page before use. This tool only writes text into local app config locations; it does not modify the target apps themselves and is not responsible for their output.
