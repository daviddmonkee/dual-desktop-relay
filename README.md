# Dual Desktop Relay (`dual-desktop-relay`)

简体中文 | [English](./README.en.md)

[![Windows Relay Simulation CI](https://github.com/daviddmonkee/dual-desktop-relay/actions/workflows/ci.yml/badge.svg)](https://github.com/daviddmonkee/dual-desktop-relay/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](./LICENSE)

在 Windows 上同时使用 **Google Antigravity** 和 **Gemini（桌面端 / 网页版）** 时，把项目上下文存在一个轻量的本地状态文件里，方便在 Antigravity 触发 5 小时滚动限流或需要长文推演时随时切换客户端继续干活，不用靠命令行，也不用每次开新会话从头解释项目背景。

---

## 灵感来源与致谢

这个项目核心的接力思路来自开源项目 **[yan5xu/code-relay](https://github.com/yan5xu/code-relay)**（MIT License），并参考了社区里其他几个轻量交接方案的做法：

* **[yan5xu/code-relay](https://github.com/yan5xu/code-relay)**：借鉴了“开工先读状态自检（Boot Sequence）”、“主动把进度写盘而不是依赖自动压缩”，以及“大段方案外置存放”的工程思路。
* **轻量化交接参考**：参考了 `YourAKShaw/handoff` 的“单文件 80 行覆盖式快照”约束，以及 `takaoumehara/cross-model-handoff` 的“跨端复制提示词”交互方式。

---

## 做了哪些裁剪和改动

原版 `code-relay` 面向包含前后端、移动端和基础设施的多仓库团队，依赖命令行工具和 `git worktree` 隔离。针对**单人开发者 + Windows 纯图形界面 + 无 CLI** 的使用场景，本项目做了以下调整：

| 对比项 | 原版 `code-relay` | 本项目 `dual-desktop-relay` |
| :--- | :--- | :--- |
| **规则文件数量** | 拆分为 `AGENTS.md`、`BOOT.md`、`CORE.md`、`DEV-FLOW.md`、`STATUS.yml` 等近 10 个文件 | 合并精简为 `GEMINI.md`、`SKILL.md`、`HANDOFF.md` 三个核心文件，减少每次冷启动读取的上下文开销 |
| **两端权限适配** | 默认所有参与接力的 Agent 都有本地终端和文件写入权限 | 适配 **Antigravity（本地可写）** 与 **Gemini 桌面端 / 网页版（只读同步或上传文件）** 的权限差异：读靠 Drive 同步或上传，写回靠末段代码块 + 本地脚本写回 |
| **触发与写回工具** | 依赖规则约束与手动维护状态文件 | 内置 `.agents/skills/dual-relay/SKILL.md` 支持自然语言交接，附带 `init-dual-relay.bat`、`save-handoff.bat` 和自动监听写回工具 `watch-handoff.bat` |

---

## 适合谁用 / 不适合谁用

### 适合的场景
* **操作系统**：Windows 10 / Windows 11。
* **工具组合**：
  * **Google Antigravity 桌面端**（主力写代码、改本地文件）；
  * **Windows 版 Gemini 桌面端**（`Alt + Space` 呼出）或 **Gemini 网页版 / PWA**（负责拆思路、审阅方案、写长文档，或在 Antigravity 限流时顶上）；
  * **Google Drive 桌面版**（推荐将工作目录设为“镜像文件 Mirror files”模式；如果暂时没有用 Google Drive，在 Gemini 网页版直接拖入 `GEMINI.md` 和 `HANDOFF.md` 也能用）。
* **典型用法**：
  * Antigravity 5 小时额度快用完时，切到 Gemini 桌面端或网页版继续推演方案，额度恢复再接回来；
  * 跨天推进一个长项目，第二天开新会话直接读取回执就能接着干。

### 不适合的场景
* 需要多个 AI **同时并行修改**同一个代码仓库（本协议严格按串行交替推进）。
* 需要多仓库协同和 `git worktree` 自动化分支流水的团队工程（建议直接使用原版 [yan5xu/code-relay](https://github.com/yan5xu/code-relay)）。

---

## 目录结构

```text
dual-desktop-relay/
├── GEMINI.md                              # 双端通用的接力约定与回执模板
├── HANDOFF.md                             # 当前任务快照（≤80 行，每次覆盖更新）
├── init-dual-relay.bat                    # 一键初始化脚本，生成目录并复制唤醒口令
├── save-handoff.bat                       # 手动触发：校验剪贴板里的 Gemini 回执并写回 HANDOFF.md
├── watch-handoff.bat                      # 按需启停：前台窗口自动监听剪贴板并写回 HANDOFF.md
├── .agents/
│   └── skills/
│       └── dual-relay/
│           └── SKILL.md                   # Antigravity 技能文件（支持自然语言触发交接）
├── outputs/                               # 超过 100 行的方案、草稿或报告放这里
│   └── .gitkeep
├── tests/
│   └── simulate-relay.ps1                 # 8 项端到端本地模拟测试套件
├── .github/workflows/ci.yml               # GitHub Actions Windows 自动模拟测试
├── .gitattributes                         # 强制 .bat 保持 CRLF，文档保持 LF
├── .gitignore
├── README.en.md                           # 英文说明文档
└── LICENSE
```

> 注：Antigravity 原生识别 `.agents/skills/`（同时也兼容旧目录名 `.agent/skills/`）。

---

## 快速开始（3 步上手）

### 第 1 步：初始化底座
把本仓库文件放到你的 Google Drive 本地镜像目录（例如 `D:\workspace\my-project`），或者把 `init-dual-relay.bat`、`save-handoff.bat`、`watch-handoff.bat` 拷进已有项目的根目录，双击运行 **`init-dual-relay.bat`**。

* 脚本会自动创建所需目录和规则文件（已存在的文件默认跳过，不会误覆盖你原来的配置；需要重置可加 `--force` 参数运行）。
* 同时会把一条唤醒口令自动写入 Windows 剪贴板。

### 第 2 步：在 Antigravity 干活并交出接力棒
1. 用 Antigravity 打开该项目文件夹正常开发（它会自动识别 `GEMINI.md` 和 `dual-relay` 技能）。
2. 当需要换端或快遇到 5 小时限流时，直接对 Antigravity 说：
   > **“保存当前进度，准备交接”**
3. Antigravity 会覆盖更新本地 `HANDOFF.md`，并在回复末尾输出一段唤醒口令。

### 第 3 步：在 Gemini 接管并把回执写回本地
1. 按 **`Alt + Space`** 呼出 Windows 版 Gemini 桌面端（或打开 Gemini 网页版），`Ctrl + V` 粘贴唤醒口令，关联云盘里的 `GEMINI.md` 和 `HANDOFF.md`（若无云盘同步就直接把这两个文件拖进输入框）发送。
2. Gemini 会按 `HANDOFF.md` 里的“下一步要做的事”接着推进；本轮结束时，它会在回复最后给出更新后的 **`HANDOFF.md` 代码块**。
3. 写回本地支持两种方式（任选其一，都会自动校验格式、剥离代码围栏并把旧版备份到 `.handoff.bak`）：
   * **手动写回**：点击代码块右上角“复制”，回本地双击 **`save-handoff.bat`**。
   * **自动监听写回**：切换前提前双击打开 **`watch-handoff.bat`**（纯前台窗口，关窗或 `Ctrl + C` 即退出），之后只要在 Gemini 点复制，本地就会自动校验写回（已屏蔽普通文本与启动前剪贴板残留，避免误触发）。
4. 等 Antigravity 额度恢复后，直接告诉它“回执已更新，继续”即可无缝衔接。

---

## 本地模拟测试

仓库内置了 8 项端到端模拟测试（覆盖编码/CRLF 体检、含空格中文路径初始化、`--force` 重置、防误覆盖、非法剪贴板拦截、围栏剥离与 `.handoff.bak` 备份、超 80 行提醒以及 `watch-handoff.bat` 自动监听闭环），全部在系统临时目录执行并自动清理，不会污染仓库或覆盖你的剪贴板：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\simulate-relay.ps1
```

---

## 目前已知的局限

1. **回执写回仍需经过剪贴板**：受限于 Windows 版 Gemini 桌面端和网页版无法直接修改本地硬盘文件，B 端结束工作后仍需点一下“复制”（配合 `save-handoff.bat` 或 `watch-handoff.bat` 完成写回）。
2. **单账号额度是错峰互补，不是容量翻倍**：在同一个 Google AI 账号下，Antigravity 的开发限流与 Gemini 客户端的日常对话通常不会同时锁死，适合“IDE 改代码 + 客户端理思路/写文档”交替推进，但底层仍受同一账号的风控限制。
3. **Google Drive 同步有几秒延迟**：如果 Antigravity 刚保存完 `HANDOFF.md` 就立刻切到 Gemini 读取，偶尔可能读到同步前的旧文件，建议保存后稍等几秒再发指令。
4. **仅限串行使用**：未做本地文件并发锁，请不要在两个客户端同时编辑同一个文件。

---

## 后续打算（Roadmap）

* **适配 Windows 本地文件夹直连**：等 Windows 版 Gemini 桌面端支持类似 macOS 版的本地目录直接挂载后，补充不依赖 Google Drive 的纯本地模式。
* **可选本地 Git 快照**：为装有 Git 的用户增加开关，每次交接写回时顺手做一次本地 commit，方便随时回滚。
* **多任务槽位**：支持按子任务代号维护多个状态快照，避免同时推进多个方向时互相覆盖。

---

## License

[MIT](./LICENSE)
