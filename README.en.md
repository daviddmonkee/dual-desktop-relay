# Dual Desktop Relay (`dual-desktop-relay`)

[简体中文](./README.md) | English

[![Windows Relay Simulation CI](https://github.com/daviddmonkee/dual-desktop-relay/actions/workflows/ci.yml/badge.svg)](https://github.com/daviddmonkee/dual-desktop-relay/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](./LICENSE)

A lightweight local state and handoff setup for Windows users switching between **Google Antigravity** and **Gemini (Desktop App / Web)**. When Antigravity hits its 5-hour rolling quota or you want to move to Gemini for longer planning/writing, you can carry full project context across without CLI tools or re-explaining everything in a fresh chat.

---

## Compliance & Fair Use (Technical Facts)

This repository is a **Markdown handoff convention + offline local text helpers**, built around normal use of official clients:

* **Local files and clipboard only**: The scripts themselves make **zero network requests** (avoid passing remote UNC paths to `--from`/`--out`, and do not put secrets or credentials inside files referenced for packing).
* **No client inspection or automation**: They never read browser cookies, credentials, app processes, or private APIs, never simulate UI clicks, and never rotate accounts or attempt to bypass rate limits.
* **How it saves quota**: Pure engineering discipline—keep non-editing tasks (brainstorming, doc drafting, code review) in Gemini consumer chat so Antigravity quota is reserved for editing and running checks, and pass targeted `file:start-end` line slices on handoff instead of reading whole files repeatedly.

---

## Inspiration & Attribution

The handoff workflow is adapted from **[yan5xu/code-relay](https://github.com/yan5xu/code-relay)** (MIT License), along with two lightweight community patterns:

* **[yan5xu/code-relay](https://github.com/yan5xu/code-relay)**: Boot-sequence state checking, explicit handoff snapshots instead of relying on automatic context compaction, and storing large artifacts outside the main state file.
* **Lightweight handoff conventions**: Inspired by `YourAKShaw/handoff` (single-file overwrite capped at 80 lines) and `takaoumehara/cross-model-handoff` (copy-paste wake-up prompt across clients).

---

## What Changed From `code-relay`

`code-relay` is built for multi-repo teams using CLI tools and `git worktree`. For a **solo developer on Windows using GUI clients without CLI dependencies**, this repo simplifies the setup:

| Area | Original `code-relay` | `dual-desktop-relay` |
| :--- | :--- | :--- |
| **Rule footprint** | Nearly 10 separate files (`AGENTS.md`, `BOOT.md`, `CORE.md`, `DEV-FLOW.md`, `STATUS.yml`, etc.) | Condensed into three core files: `GEMINI.md`, `SKILL.md`, and `HANDOFF.md` |
| **Roles & permissions** | Assumes every agent can read/write local files and run terminal commands | Splits responsibilities between **Antigravity (local coding/tests)** and **Gemini Desktop/Web (read-only via Drive or packed slices for planning/review/docs)** with line-range targeting |
| **Zero-dependency helpers** | Rule-driven conventions and manual updates | Built-in `.agents/skills/dual-relay/SKILL.md`, plus double-click helpers for init, write-back, clipboard watching, line-sliced prompt packing, multi-slot switching, rollback, and local cooldown timer |

---

## When to Use (and When Not To)

### Good fit
* **OS**: Windows 10 / Windows 11.
* **Setup**:
  * **Google Antigravity** for local editing, coding, and verification;
  * **Gemini Desktop App for Windows** (`Alt + Space`) or **Gemini Web / PWA** for architecture notes, reviews, long drafts, or continuing work during Antigravity cooldowns;
  * **Google Drive for Desktop** set to **Mirror files** — or **no Drive at all** using `pack-prompt.bat` to pack the context straight to your clipboard.

### Not a good fit
* Multiple AI agents editing the **same repository concurrently** (this protocol is strictly serial).
* Multi-repo team pipelines built around `git worktree` (use [yan5xu/code-relay](https://github.com/yan5xu/code-relay) directly).

---

## Repository Layout

```text
dual-desktop-relay/
├── GEMINI.md                              # Shared role split, line-range rules & handoff template
├── HANDOFF.md                             # Current snapshot (<= 80 lines, overwritten each turn)
├── init-dual-relay.bat                    # Initialize folders/rules and copy wake-up prompt
├── save-handoff.bat                       # Validate clipboard block, save history, optional --git-commit
├── watch-handoff.bat                      # Optional foreground clipboard watcher, optional --git-commit
├── pack-prompt.bat                        # Drive-free packer: rules, handoff, small outputs & line slices + token budget
├── slot.bat                               # Multi-task slot switcher (list / save / use)
├── rollback-handoff.bat                   # Restore any of the last 10 snapshots in .handoff-history/
├── quota-timer.bat                        # Purely local 5h cooldown memo (.relay-quota.json)
├── .agents/
│   └── skills/
│       └── dual-relay/
│           └── SKILL.md                   # Antigravity skill for handoffs & quota-saving reminders
├── examples/                              # Sample Antigravity -> Gemini handoff pair
├── outputs/                               # Long drafts, reports, or plans (> 100 lines)
│   └── .gitkeep
├── tests/
│   └── simulate-relay.ps1                 # 18-case end-to-end simulation test suite
├── .github/workflows/ci.yml               # GitHub Actions Windows CI
├── .gitattributes                         # Enforce CRLF for .bat and LF for markdown/text
├── .gitignore
├── CHANGELOG.md
├── README.md                              # Chinese README
└── LICENSE
```

---

## Quick Start (3 Steps)

### 1. Initialize the workspace
Place these files in your Google Drive mirrored folder (or copy the `.bat` files into an existing project root) and double-click **`init-dual-relay.bat`**.

* Existing `GEMINI.md`, `SKILL.md`, and `HANDOFF.md` files are skipped by default so existing setups are not overwritten (pass `--force` to reset).
* A ready-to-paste wake-up prompt is copied to your Windows clipboard.

### 2. Work in Antigravity and hand off
1. Open the folder in Antigravity (it picks up `GEMINI.md` and `.agents/skills/dual-relay/SKILL.md` automatically).
2. Keep pure brainstorming, reviews, and long drafts in Gemini to save Antigravity quota for code edits and tests. When you want to switch clients or hit a quota limit, tell Antigravity:
   > **"Save current progress and prepare handoff"** (or **"保存当前进度，准备交接"**)
3. Antigravity updates `HANDOFF.md` with `file:start-end` line ranges and outputs the wake-up prompt.

### 3. Continue in Gemini and write back locally
1. **Load context (two options)**:
   * **With Google Drive**: Press `Alt + Space` to open Gemini Desktop (or Gemini Web), paste the wake-up prompt, and attach/reference `GEMINI.md` and `HANDOFF.md`.
   * **Without Google Drive**: Double-click **`pack-prompt.bat`**. It packs `GEMINI.md`, `HANDOFF.md`, referenced `outputs/*.md` (<= 300 lines), and referenced `file:start-end` code slices (capped at 200 lines per slice, with path-traversal protection), printing a rough token estimate and warning if above `--budget` (default `24000` chars). Paste straight into Gemini.
2. Gemini continues from the next-step instruction and prints an updated **`HANDOFF.md` code block** at the end of its response.
3. **Write back locally (two options)** — both strip markdown fences, keep `.handoff.bak` + the last 10 snapshots in `.handoff-history/`, and optionally support `--git-commit` to commit **only** `HANDOFF.md` without touching other workspace changes:
   * **Manual**: Click **Copy** on the code block and double-click **`save-handoff.bat`**.
   * **Auto-watch**: Launch **`watch-handoff.bat`** beforehand (foreground window; close or press `Ctrl + C` to stop). Copying a valid handoff block updates `HANDOFF.md` automatically.
4. Once back in Antigravity, tell it the handoff file is updated and to continue; it reads the targeted line ranges directly instead of scanning whole files.

---

## Extra Utilities

* **Local 5h cooldown memo (`quota-timer.bat`)**: Run `quota-timer.bat start` / `status` / `clear` (or double-click for the menu). Stores timestamps locally in `.relay-quota.json` with zero network calls or process probing.
* **Multi-slot switching (`slot.bat`)**: Double-click for an interactive menu or run `slot.bat use feature-ui` to switch tasks while keeping a single `HANDOFF.md` at the project root.
* **Snapshot rollback (`rollback-handoff.bat`)**: Double-click to browse `.handoff-history/` and restore any previous snapshot (or run `rollback-handoff.bat --latest`).
* **Examples**: See [01-antigravity-handoff.md](./examples/01-antigravity-handoff.md) and [02-gemini-return-handoff.md](./examples/02-gemini-return-handoff.md).

---

## Local Simulation Tests

Run the **18-case** simulation suite locally (runs inside a temporary directory and restores plain-text clipboard content on exit):

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\simulate-relay.ps1
```

---

## Known Limitations

1. **Clipboard step required for write-back**: Because Gemini Desktop/Web on Windows cannot edit local disk files directly, copying the final code block is still needed.
2. **Shared account quota behavior**: On a single Google AI plan, Antigravity coding limits and Gemini consumer chat limits are separate in practice, making them complementary for alternating work rather than doubling raw capacity.
3. **Google Drive sync lag**: When using Drive, wait a few seconds after saving `HANDOFF.md` before asking Gemini to read it (or use `pack-prompt.bat` directly).
4. **Serial workflow only**: Do not edit the same file in both clients at once.

---

## Roadmap

* Direct local folder mode once Windows Gemini Desktop supports local directory mounting.
* Optional prompt variants for other desktop/web AI clients.

---

## License

[MIT](./LICENSE)
