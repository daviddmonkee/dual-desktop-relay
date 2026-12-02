# Dual Desktop Relay (`dual-desktop-relay`)

[简体中文](./README.md) | English

[![Windows Relay Simulation CI](https://github.com/daviddmonkee/dual-desktop-relay/actions/workflows/ci.yml/badge.svg)](https://github.com/daviddmonkee/dual-desktop-relay/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](./LICENSE)

A lightweight local state and handoff setup for Windows users switching between **Google Antigravity** and **Gemini (Desktop App / Web)**. When Antigravity hits its 5-hour rolling quota or you want to move to Gemini for longer planning/writing, you can carry full project context across without CLI tools or re-explaining everything in a fresh chat.

---

## Compliance & Fair Use (Technical Facts)

This repository is a **Markdown handoff convention + offline local text helpers**, built around normal use of official clients:

* **Local, non-invasive by design**: The scripts themselves make **zero `app.asar` patching, zero CDP injection, zero process inspection, zero cookie/credential reading, and zero outbound network requests** (`--from`, `--out`, and `--watch-file` accept external paths; avoid untrusted UNC paths).
* **Secret redaction before paste**: `pack-prompt.bat` scans packed context for common API keys, GitHub PATs (`ghp_`/`github_pat_`), and PEM private keys by default and replaces them with `[REDACTED_SECRET]` (pass `--no-redact` to disable; Drive-synced or manually uploaded files bypass `pack-prompt.bat`).
* **How it saves quota**: Keep non-editing work (brainstorming, doc drafting, code review) in Gemini consumer chat, pass targeted `file:start-end` slices on handoff, and monitor local handoff water-level via `relay.bat` instead of reading whole files repeatedly.

---

## Inspiration & Attribution

The workflow adapts ideas from **[yan5xu/code-relay](https://github.com/yan5xu/code-relay)** (MIT License) and community context tools:

* **[yan5xu/code-relay](https://github.com/yan5xu/code-relay)**: Boot-sequence state checking, explicit handoff snapshots instead of automatic compaction, and externalizing large artifacts.
* **[elviscjn-cjn/antigravity-context-viewer](https://github.com/elviscjn-cjn/antigravity-context-viewer)** (MIT License): Inspired the context water-level bar and per-part token budget breakdown in `relay.bat`. To preserve client integrity without modifying official app binaries, this repo implements it strictly via **local read-only estimation** on workspace files.
* **Lightweight handoff conventions**: Inspired by `YourAKShaw/handoff` (80-line single-file overwrite cap) and `takaoumehara/cross-model-handoff` (copy-paste wake-up prompt).

---

## What Changed From `code-relay`

| Area | Original `code-relay` | `dual-desktop-relay` |
| :--- | :--- | :--- |
| **Rule footprint** | Nearly 10 separate control files | Condensed into `GEMINI.md`, `SKILL.md`, and `HANDOFF.md` |
| **Roles & permissions** | Assumes every agent can edit local files and run terminal commands | Splits responsibilities between **Antigravity (local coding/tests)** and **Gemini Desktop/Web (planning/review/docs)** with line-range targeting |
| **Zero-dependency helpers** | Rule-driven conventions and manual updates | Unified `relay.bat` dashboard plus double-click helpers for init, atomic write-back, clipboard watching, streaming prompt packing with secret redaction, slot-isolated rollback, and local cooldown memo |

---

## When to Use (and When Not To)

### Good fit
* **OS**: Windows 10 / Windows 11.
* **Setup**:
  * **Google Antigravity** for local coding and verification;
  * **Gemini Desktop App for Windows** (`Alt + Space`) or **Gemini Web / PWA** for planning, reviews, long drafts, or continuing during cooldowns;
  * **Google Drive for Desktop** set to **Mirror files** — or **no Drive at all** using `relay.bat` (`[1]`) / `pack-prompt.bat`.

### Not a good fit
* Multiple AI agents editing the **same repository concurrently** (strictly serial).
* Multi-repo pipelines built around `git worktree` (use [yan5xu/code-relay](https://github.com/yan5xu/code-relay) directly).

---

## Repository Layout

```text
dual-desktop-relay/
├── relay.bat                              # Unified console & local context water-level dashboard
├── GEMINI.md                              # Shared role split, line-range rules & handoff template
├── HANDOFF.md                             # Current snapshot (<= 80 lines, atomic overwrite)
├── init-dual-relay.bat                    # Initialize folders/rules and copy wake-up prompt
├── save-handoff.bat                       # Validate clipboard block, slot-isolated history, --git-commit
├── watch-handoff.bat                      # Foreground clipboard watcher, slot-isolated history, --git-commit
├── pack-prompt.bat                        # Streaming prompt packer with secret redaction & token budget
├── slot.bat                               # Multi-task slot switcher (list / save / use)
├── rollback-handoff.bat                   # Restore snapshots from .handoff-history/<slot>/
├── quota-timer.bat                        # Purely local 5h cooldown memo (.relay-quota.json)
├── .agents/
│   └── skills/
│       └── dual-relay/
│           └── SKILL.md                   # Antigravity skill for handoffs & quota-saving reminders
├── examples/                              # Sample Antigravity -> Gemini handoff pair
├── outputs/                               # Long drafts, reports, or plans (> 100 lines)
│   └── .gitkeep
├── tests/
│   └── simulate-relay.ps1                 # 25-case end-to-end simulation test suite
├── .github/workflows/ci.yml               # GitHub Actions Windows CI
├── .gitattributes                         # Enforce CRLF for .bat and LF for markdown/text
├── .gitignore
├── CHANGELOG.md
├── README.md                              # Chinese README
└── LICENSE
```

---

## Quick Start (Start From `relay.bat`)

### 1. Initialize the workspace
Place these files in your Google Drive mirrored folder (or copy the `.bat` files into an existing project root), double-click **`relay.bat`** and press `[7]` (or run `init-dual-relay.bat`):

* Existing `GEMINI.md`, `SKILL.md`, and `HANDOFF.md` files are skipped by default (pass `--force` to reset).
* A wake-up prompt is copied to your clipboard.

### 2. Work in Antigravity and hand off
1. Open the folder in Antigravity (picks up `GEMINI.md` and `.agents/skills/dual-relay/SKILL.md`).
2. Keep pure brainstorming, reviews, and long drafts in Gemini to reserve Antigravity quota for code edits and tests. When ready to switch, tell Antigravity:
   > **"Save current progress and prepare handoff"** (or **"保存当前进度，准备交接"**)
3. Antigravity updates `HANDOFF.md` with `file:start-end` line ranges.

### 3. Continue in Gemini and write back locally
1. **Load context (two options)**:
   * **With Google Drive**: Press `Alt + Space` to open Gemini Desktop (or Gemini Web), paste the wake-up prompt, and attach/reference `GEMINI.md` and `HANDOFF.md`.
   * **Without Google Drive**: Press `[1]` in `relay.bat` (or run `pack-prompt.bat`). It streams `GEMINI.md`, `HANDOFF.md`, referenced `outputs/*.md` (<= 300 lines), and `file:start-end` slices (<= 200 lines, reparse-point & traversal safe), redacts detected secrets, and copies to clipboard.
2. Gemini prints an updated **`HANDOFF.md` code block** at the end of its response.
3. **Write back locally**: Press `[2]` in `relay.bat` (`save-handoff.bat`) after clicking Copy, or launch `[3]` (`watch-handoff.bat`) beforehand. Snapshots are stored per slot in `.handoff-history/<slot>/` (up to 10 per slot), with optional `--git-commit` to commit only `HANDOFF.md`.
4. Back in Antigravity, tell it the handoff file is updated and to continue.

---

## Local Simulation Tests

Run the **25-case** simulation suite locally (runs inside a temporary directory and restores plain-text clipboard content on exit):

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\simulate-relay.ps1
```

---

## Known Limitations

1. **Clipboard step required for write-back**: Gemini Desktop/Web on Windows cannot edit local disk files directly.
2. **Local water-level estimation only**: `relay.bat` estimates size from local project files without reading Antigravity private runtime internals or live account quota.
3. **Google Drive sync lag**: Wait a few seconds after saving `HANDOFF.md` when using Drive (or use `pack-prompt.bat` directly).
4. **Serial workflow only**: Do not edit the same file in both clients simultaneously.

---

## License

[MIT](./LICENSE)
