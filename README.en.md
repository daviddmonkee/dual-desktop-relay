# Dual Desktop Relay (`dual-desktop-relay`)

[简体中文](./README.md) | English

[![Windows Relay Simulation CI](https://github.com/daviddmonkee/dual-desktop-relay/actions/workflows/ci.yml/badge.svg)](https://github.com/daviddmonkee/dual-desktop-relay/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](./LICENSE)

A lightweight local state and handoff setup for Windows users switching between **Google Antigravity** and **Gemini (Desktop App / Web)**. When Antigravity hits its 5-hour rolling quota or you want to move to Gemini for longer planning/writing, you can keep full project context without CLI tools or re-explaining everything in a fresh chat.

---

## Inspiration & Attribution

The handoff workflow is adapted from **[yan5xu/code-relay](https://github.com/yan5xu/code-relay)** (MIT License), along with two lightweight community patterns:

* **[yan5xu/code-relay](https://github.com/yan5xu/code-relay)**: Boot-sequence state checking, explicit handoff snapshots instead of relying on automatic context compaction, and storing large artifacts outside the main state file.
* **Lightweight handoff conventions**: Inspired by `YourAKShaw/handoff` (single-file overwrite capped at 80 lines) and `takaoumehara/cross-model-handoff` (copy-paste wake-up prompt across clients).

---

## What Changed From `code-relay`

`code-relay` is designed for multi-repo teams using CLI tools and `git worktree`. For a **solo developer on Windows using GUI clients without CLI dependencies**, this repo simplifies the setup:

| Area | Original `code-relay` | `dual-desktop-relay` |
| :--- | :--- | :--- |
| **Rule footprint** | Nearly 10 separate files (`AGENTS.md`, `BOOT.md`, `CORE.md`, `DEV-FLOW.md`, `STATUS.yml`, etc.) | Condensed into three files: `GEMINI.md`, `SKILL.md`, and `HANDOFF.md` |
| **Client permissions** | Assumes every agent can read/write local files and run terminal commands | Handles asymmetric access between **Antigravity (local read/write)** and **Gemini Desktop/Web (read-only via Google Drive or manual upload)** using an end-of-reply block + local helper scripts |
| **Triggers & write-back** | Rule-driven conventions and manual updates | Built-in `.agents/skills/dual-relay/SKILL.md` for natural-language handoffs, plus zero-dependency `.bat` helpers (`init-dual-relay.bat`, `save-handoff.bat`, `watch-handoff.bat`) |

---

## When to Use (and When Not To)

### Good fit
* **OS**: Windows 10 / Windows 11.
* **Setup**:
  * **Google Antigravity** for local editing and coding;
  * **Gemini Desktop App for Windows** (`Alt + Space`) or **Gemini Web / PWA** for architecture notes, reviews, long drafts, or continuing work during Antigravity cooldowns;
  * **Google Drive for Desktop** set to **Mirror files** (if you don't use Google Drive, you can still upload `GEMINI.md` and `HANDOFF.md` directly in Gemini Web).

### Not a good fit
* Multiple AI agents editing the **same repository concurrently** (this protocol is strictly serial).
* Multi-repo team pipelines built around `git worktree` (use [yan5xu/code-relay](https://github.com/yan5xu/code-relay) directly).

---

## Repository Layout

```text
dual-desktop-relay/
├── GEMINI.md                              # Shared boot & handoff rules for both clients
├── HANDOFF.md                             # Current snapshot (<= 80 lines, overwritten each turn)
├── init-dual-relay.bat                    # Initialize folders/rules and copy wake-up prompt
├── save-handoff.bat                       # Validate clipboard handoff block and save to HANDOFF.md
├── watch-handoff.bat                      # Optional foreground clipboard watcher for auto write-back
├── .agents/
│   └── skills/
│       └── dual-relay/
│           └── SKILL.md                   # Antigravity skill for natural-language handoffs
├── outputs/                               # Long drafts, reports, or plans (> 100 lines)
│   └── .gitkeep
├── tests/
│   └── simulate-relay.ps1                 # 8-case end-to-end simulation test suite
├── .github/workflows/ci.yml               # GitHub Actions Windows CI
├── .gitattributes                         # Enforce CRLF for .bat and LF for markdown/text
├── .gitignore
├── README.md                              # Chinese README
└── LICENSE
```

---

## Quick Start (3 Steps)

### 1. Initialize the workspace
Place these files in your Google Drive mirrored folder (or copy the three `.bat` files into an existing project root) and double-click **`init-dual-relay.bat`**.

* Existing `GEMINI.md`, `SKILL.md`, and `HANDOFF.md` files are skipped by default so existing setups are not overwritten (pass `--force` to reset).
* A ready-to-paste wake-up prompt is copied to your Windows clipboard.

### 2. Work in Antigravity and hand off
1. Open the folder in Antigravity (it picks up `GEMINI.md` and `.agents/skills/dual-relay/SKILL.md` automatically).
2. When you want to switch clients or hit a quota limit, tell Antigravity:
   > **"Save current progress and prepare handoff"** (or in Chinese: **"保存当前进度，准备交接"**)
3. Antigravity updates `HANDOFF.md` and outputs the wake-up prompt at the end of its reply.

### 3. Continue in Gemini and write back locally
1. Press **`Alt + Space`** to open Gemini Desktop (or open Gemini Web), paste the wake-up prompt, and attach/reference `GEMINI.md` and `HANDOFF.md`.
2. Gemini continues from the next-step instruction and prints an updated **`HANDOFF.md` code block** at the end of its response.
3. Write it back locally using either option (both validate headers/fields, strip markdown fences, and back up the previous version to `.handoff.bak`):
   * **Manual**: Click **Copy** on the code block and double-click **`save-handoff.bat`**.
   * **Auto-watch**: Launch **`watch-handoff.bat`** beforehand (foreground window; close or press `Ctrl + C` to stop). Copying a valid handoff block updates `HANDOFF.md` automatically.
4. Once back in Antigravity, tell it the handoff file is updated and to continue.

---

## Local Simulation Tests

Run the 8-case simulation suite locally (runs inside a temporary directory and restores your clipboard on exit):

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\simulate-relay.ps1
```

---

## Known Limitations

1. **Clipboard step required for write-back**: Because Gemini Desktop/Web on Windows cannot edit local disk files directly, copying the final code block is still needed.
2. **Shared account quota behavior**: On a single Google AI plan, Antigravity coding limits and Gemini consumer chat limits are separate in practice, making them complementary for alternating work rather than doubling raw capacity.
3. **Google Drive sync lag**: Wait a few seconds after saving `HANDOFF.md` before asking Gemini to read it from Drive.
4. **Serial workflow only**: Do not edit the same file in both clients at once.

---

## Roadmap

* Direct local folder mode once Windows Gemini Desktop supports local directory mounting.
* Optional local Git auto-commit snapshot on each handoff write-back.
* Multi-slot handoff snapshots for parallel sub-projects.

---

## License

[MIT](./LICENSE)
