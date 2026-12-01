# Dual Desktop Relay (`dual-desktop-relay`)

简体中文 | [English](./README.en.md)

[![Windows Relay Simulation CI](https://github.com/daviddmonkee/dual-desktop-relay/actions/workflows/ci.yml/badge.svg)](https://github.com/daviddmonkee/dual-desktop-relay/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](./LICENSE)

在 Windows 上同时使用 **Google Antigravity** 和 **Gemini（桌面端 / 网页版）** 时，把项目上下文存在一个轻量的本地状态文件里，方便在 Antigravity 触发 5 小时滚动限流或需要长文推演时随时切换客户端继续干活，不用靠命令行，也不用每次开新会话从头解释项目背景。

---

## 合规与使用边界（技术事实说明）

本项目是一套 **Markdown 交接约定 + 离线文本辅助脚本**，围绕官方客户端既有能力组织工作流：

* **仅读写本地目录与系统剪贴板**：脚本本身**不主动发起任何网络请求**（注意避免给 `--from` / `--out` 传入外部网络共享路径，并避免将敏感密钥或凭据写入待打包的代码切片或 `outputs/` 文件）。
* **不触碰客户端与账号**：不读取浏览器 Cookie、账号凭据、本地应用进程或私有接口，不模拟鼠标点击，也不做多账号切号或任何绕过风控/限流的操作。
* **如何减少额度浪费**：靠的是最直接的工程分工与上下文瘦身——把不需要改本地文件的方案讨论、代码审阅和长文草稿分流给 Gemini 消费端；交接时通过精确行号切片只带出需要的几十行代码，避免每次恢复对话都整文件盲读。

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
| **两端权限与分工** | 默认所有参与接力的 Agent 都有本地终端和文件写入权限 | 适配 **Antigravity（本地编码/验证）** 与 **Gemini 桌面端 / 网页版（只读同步或上传，负责讨论/审阅/长文）**，支持行号范围定向读写 |
| **零依赖脚本配套** | 依赖规则约束与手动维护状态文件 | 内置 `.agents/skills/dual-relay/SKILL.md`，提供初始化、写回、监听、切片打包、多槽位切换、历史回滚与本地冷却计时全套双击脚本 |

---

## 适合谁用 / 不适合谁用

### 适合的场景
* **操作系统**：Windows 10 / Windows 11。
* **工具组合**：
  * **Google Antigravity 桌面端**（主力写代码、改本地文件、跑验证）；
  * **Windows 版 Gemini 桌面端**（`Alt + Space` 呼出）或 **Gemini 网页版 / PWA**（负责拆思路、审阅方案、写长文档，或在 Antigravity 限流时顶上）；
  * **Google Drive 桌面版**（推荐将工作目录设为“镜像文件 Mirror files”模式）；**如果没有用 Google Drive，直接运行 `pack-prompt.bat` 也能一键把上下文打包复制到剪贴板带走**。

### 不适合的场景
* 需要多个 AI **同时并行修改**同一个代码仓库（本协议严格按串行交替推进）。
* 需要多仓库协同和 `git worktree` 自动化分支流水的团队工程（建议直接使用原版 [yan5xu/code-relay](https://github.com/yan5xu/code-relay)）。

---

## 目录结构

```text
dual-desktop-relay/
├── GEMINI.md                              # 双端分工约定、行号定位规则与回执模板
├── HANDOFF.md                             # 当前任务快照（≤80 行，每次覆盖更新）
├── init-dual-relay.bat                    # 一键初始化脚本，生成目录并复制唤醒口令
├── save-handoff.bat                       # 手动写回：校验剪贴板回执，存历史快照，支持 --git-commit
├── watch-handoff.bat                      # 按需启停：前台自动监听剪贴板写回，支持 --git-commit
├── pack-prompt.bat                        # 无 Drive 打包：整合规则、回执、小型产出与行号代码切片并估算 Token
├── slot.bat                               # 多任务槽位切换：list / save / use（不破坏根目录单文件）
├── rollback-handoff.bat                   # 历史快照回滚：查看或恢复 .handoff-history/ 中的任意版本
├── quota-timer.bat                        # 纯本地 5 小时冷却计时备忘（仅读写 .relay-quota.json）
├── .agents/
│   └── skills/
│       └── dual-relay/
│           └── SKILL.md                   # Antigravity 技能文件（支持自然语言触发交接与省额分流提醒）
├── examples/                              # 真实交接与写回对照样例
├── outputs/                               # 超过 100 行的方案、草稿或报告放这里
│   └── .gitkeep
├── tests/
│   └── simulate-relay.ps1                 # 18 项端到端本地模拟测试套件
├── .github/workflows/ci.yml               # GitHub Actions Windows 自动模拟测试
├── .gitattributes                         # 强制 .bat 保持 CRLF，文档保持 LF
├── .gitignore
├── CHANGELOG.md
├── README.en.md                           # 英文说明文档
└── LICENSE
```

> 注：Antigravity 原生识别 `.agents/skills/`（同时也兼容旧目录名 `.agent/skills/`）。

---

## 快速开始（3 步上手）

### 第 1 步：初始化底座
把本仓库文件放到你的 Google Drive 本地镜像目录（例如 `D:\workspace\my-project`），或者把根目录的 `.bat` 脚本拷进已有项目的根目录，双击运行 **`init-dual-relay.bat`**。

* 脚本会自动创建所需目录和规则文件（已存在的文件默认跳过，不会误覆盖原有配置；需要重置可加 `--force` 参数运行）。
* 同时会把一条唤醒口令自动写入 Windows 剪贴板。

### 第 2 步：在 Antigravity 干活并交出接力棒
1. 用 Antigravity 打开该项目文件夹正常开发（它会自动识别 `GEMINI.md` 和 `dual-relay` 技能）。
2. 纯方案脑暴、长文草稿或代码审阅可直接切换去 Gemini 端处理，把 Antigravity 额度留给改代码和跑测试；当需要换端或遇到 5 小时限流时，对 Antigravity 说：
   > **“保存当前进度，准备交接”**
3. Antigravity 会按 `文件路径:起始行-结束行` 格式更新本地 `HANDOFF.md`，并在回复末尾输出唤醒口令。

### 第 3 步：在 Gemini 接管并把回执写回本地
1. **接入上下文（两种方式任选）**：
   * **挂载了 Google Drive**：按 `Alt + Space` 呼出 Gemini 桌面端（或打开网页版），`Ctrl + V` 粘贴唤醒口令并关联云盘里的 `GEMINI.md` 和 `HANDOFF.md`。
   * **未挂载 Google Drive**：双击 **`pack-prompt.bat`**，脚本会自动打包 `GEMINI.md`、`HANDOFF.md`、引用的小型 `outputs/*.md`（≤300 行）以及 `HANDOFF.md` 里标注的 `文件:起始行-结束行` 代码切片（单切片上限 200 行，禁止路径穿越），并在控制台显示粗略 Token 估算与预算提醒（默认 `--budget 24000` 字符）。切到 Gemini 直接 `Ctrl + V` 发送即可。
2. Gemini 会按 `HANDOFF.md` 里的“下一步要做的事”接着推进；本轮结束时，它会在回复最后给出更新后的 **`HANDOFF.md` 代码块**。
3. **写回本地（两种方式任选）**：
   * **手动写回**：点击代码块右上角“复制”，回本地双击 **`save-handoff.bat`**。
   * **自动监听写回**：切换前提前双击打开 **`watch-handoff.bat`**（纯前台窗口，关窗或 `Ctrl + C` 即退出），在 Gemini 点复制后会自动校验写回。
   * 两种方式都会自动剥离代码围栏、备份上一版到 `.handoff.bak`、并在 `.handoff-history/` 中保留最近 10 份时间戳快照；对已初始化 Git 的仓库，还可附加 `--git-commit` 参数仅提交 `HANDOFF.md`（不碰工作区其他改动）。
4. 等 Antigravity 额度恢复后，直接告诉它“回执已更新，继续”，它会先读 `HANDOFF.md` 再按标出的行号区间定向修改。

---

## 进阶工具速查

* **纯本地 5 小时冷却备忘（`quota-timer.bat`）**：触发限流时双击记录开始时间（或运行 `quota-timer.bat start` / `status` / `clear`），仅读写本地 `.relay-quota.json` 计算剩余倒计时，提示在冷却期间可转交 Gemini 的任务。
* **多任务切换（`slot.bat`）**：双击打开菜单，或在终端执行 `slot.bat use feature-ui` 切换新分支任务；切走前会自动保存原槽位进度，根目录始终只保持一份当前激活的 `HANDOFF.md`。
* **误覆盖回滚（`rollback-handoff.bat`）**：双击查看 `.handoff-history/` 里的最近 10 份快照，按序号回车即可恢复（或运行 `rollback-handoff.bat --latest` 恢复上一版）。
* **真实对照范例**：见 [examples/](./examples/) 下的 [01-antigravity-handoff.md](./examples/01-antigravity-handoff.md) 与 [02-gemini-return-handoff.md](./examples/02-gemini-return-handoff.md)。

---

## 本地模拟测试

仓库内置了 **18 项端到端模拟测试**（覆盖编码/CRLF 体检、含空格中文路径初始化、`--force` 重置、防误覆盖、非法剪贴板与打包提示词回流拦截、围栏剥离与备份、超 80 行提醒、`watch-handoff.bat` 自动监听闭环、`pack-prompt.bat` 打包与大文件保护、`slot.bat` 多槽位防串台、`rollback-handoff.bat` 历史回滚与唯一备份防自毁、`--git-commit` 隔离提交与非 Git 目录降级、精确行号切片与重解析点/路径穿越防护、Token 预算提醒以及 `quota-timer.bat` 本地计时生命周期），全部在系统临时目录执行并自动清理：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\simulate-relay.ps1
```

---

## 目前已知的局限

1. **回执写回仍需经过剪贴板**：受限于 Windows 版 Gemini 桌面端和网页版无法直接修改本地硬盘文件，B 端结束工作后仍需点一下“复制”（配合 `save-handoff.bat` 或 `watch-handoff.bat` 完成写回）。
2. **单账号额度是错峰互补，不是容量翻倍**：在同一个 Google AI 账号下，Antigravity 的开发限流与 Gemini 客户端的日常对话通常不会同时锁死，适合“IDE 改代码 + 客户端理思路/写文档”交替推进，但底层仍受同一账号的风控限制。
3. **Google Drive 同步有几秒延迟**：如果使用 Drive 同步，保存 `HANDOFF.md` 后建议稍等几秒再让 Gemini 读取（或直接使用 `pack-prompt.bat` 绕过等待）。
4. **仅限串行使用**：未做本地文件并发锁，请不要在两个客户端同时编辑同一个文件。

---

## 后续打算（Roadmap）

* **适配 Windows 本地文件夹直连**：等 Windows 版 Gemini 桌面端支持类似 macOS 版的本地目录直接挂载后，补充不依赖 Drive 和剪贴板打包的纯本地模式。
* **多模型扩展模板**：视社区反馈补充面向其他桌面端/网页端 AI 的精简交接提示词变体。

---

## License

[MIT](./LICENSE)
