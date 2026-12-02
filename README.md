# Dual Desktop Relay (`dual-desktop-relay`)

简体中文 | [English](./README.en.md)

[![Windows Relay Simulation CI](https://github.com/daviddmonkee/dual-desktop-relay/actions/workflows/ci.yml/badge.svg)](https://github.com/daviddmonkee/dual-desktop-relay/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](./LICENSE)

在 Windows 上同时使用 **Google Antigravity** 和 **Gemini（桌面端 / 网页版）** 时，把项目上下文存在一个轻量的本地状态文件里，方便在 Antigravity 触发 5 小时滚动限流或需要长文推演时随时切换客户端继续干活，不用靠命令行，也不用每次开新会话从头解释项目背景。

---

## 合规与使用边界（技术事实说明）

本项目是一套 **Markdown 交接约定 + 离线文本辅助脚本**，围绕官方客户端既有能力组织工作流：

* **纯本地零侵入**：脚本自身不修改或解包客户端 `app.asar`、不做 CDP 注入、不探测应用进程、不读取 Cookie 或账号凭据，也不主动发起网络请求（`--from` / `--out` / `--watch-file` 允许传入外部路径，请勿传入不可信网络共享路径）。
* **隐私防误泄保护**：`pack-prompt.bat` 在打包发送给网页端前，默认对常见 API Key / GitHub PAT（含 `github_pat_`）与 PEM 私钥做本地脱敏（替换为 `[REDACTED_SECRET]`，可用 `--no-redact` 关闭）；直接上传或经 Google Drive 同步的文件不在打包扫描范围内。
* **如何减少额度浪费**：把不需要改本地文件的方案讨论、代码审阅和长文草稿分流给 Gemini 消费端；交接时通过 `file:start-end` 精确切片只带出需要的代码，并用 `relay.bat` 查看本地上下文水位，避免每次恢复对话都整文件盲读。

---

## 灵感来源与致谢

这个项目核心的接力思路来自开源项目 **[yan5xu/code-relay](https://github.com/yan5xu/code-relay)**（MIT License），并吸收了社区里几个优秀工具的工程思路：

* **[yan5xu/code-relay](https://github.com/yan5xu/code-relay)**：借鉴了“开工先读状态自检（Boot Sequence）”、“主动把进度写盘而不是依赖自动压缩”，以及“大段方案外置存放”的工程思路。
* **[elviscjn-cjn/antigravity-context-viewer](https://github.com/elviscjn-cjn/antigravity-context-viewer)**（MIT License）：借鉴了上下文水位进度条与分项 Token 体积可见化的设计理念。本项目为遵守客户端完整性、避免改写官方二进制文件，采用**纯本地只读估算**路线在 `relay.bat` 中实现轻量化项目上下文看板。
* **轻量化交接参考**：参考了 `YourAKShaw/handoff` 的“单文件 80 行覆盖式快照”约束，以及 `takaoumehara/cross-model-handoff` 的“跨端复制提示词”交互方式。

---

## 做了哪些裁剪和改动

| 对比项 | 原版 `code-relay` | 本项目 `dual-desktop-relay` |
| :--- | :--- | :--- |
| **规则文件数量** | 拆分为近 10 个独立控制文件 | 合并精简为 `GEMINI.md`、`SKILL.md`、`HANDOFF.md` 三件套 |
| **两端权限与分工** | 默认所有 Agent 均有本地终端与写入权限 | 适配 **Antigravity（本地编码/验证）** 与 **Gemini 桌面端 / 网页版（只读同步或上传，负责讨论/审阅/长文）** |
| **零依赖脚本配套** | 依赖规则约束与手动维护状态文件 | 提供统一总控看板 `relay.bat` 及打包、写回、监听、多槽位、槽位隔离回滚与本地冷却计时全套双击脚本 |

---

## 适合谁用 / 不适合谁用

### 适合的场景
* **操作系统**：Windows 10 / Windows 11。
* **工具组合**：
  * **Google Antigravity 桌面端**（主力写代码、改本地文件、跑验证）；
  * **Windows 版 Gemini 桌面端**（`Alt + Space` 呼出）或 **Gemini 网页版 / PWA**（负责拆思路、审阅方案、写长文档，或在 Antigravity 限流时顶上）；
  * **Google Drive 桌面版**（推荐将工作目录设为“镜像文件 Mirror files”模式）；**如果没有用 Google Drive，直接用 `relay.bat`（选项 `[1]`）或 `pack-prompt.bat` 一键打包到剪贴板就能直接带走**。

### 不适合的场景
* 需要多个 AI **同时并行修改**同一个代码仓库（本协议严格按串行交替推进）。
* 需要多仓库协同和 `git worktree` 自动化分支流水的团队工程（建议直接使用原版 [yan5xu/code-relay](https://github.com/yan5xu/code-relay)）。

---

## 目录结构

```text
dual-desktop-relay/
├── relay.bat                              # 统一总控入口与纯本地上下文水位看板（日常推荐双击此文件）
├── GEMINI.md                              # 双端分工约定、行号定位规则与回执模板
├── HANDOFF.md                             # 当前任务快照（≤80 行，原子覆盖更新）
├── init-dual-relay.bat                    # 一键初始化脚本，生成目录并复制唤醒口令
├── save-handoff.bat                       # 手动写回：校验剪贴板回执，按槽位存历史，支持 --git-commit
├── watch-handoff.bat                      # 按需启停：前台自动监听剪贴板写回，支持 --git-commit
├── pack-prompt.bat                        # 无 Drive 打包：流式读取规则/产出/代码切片 + 自动脱敏 + Token 估算
├── slot.bat                               # 多任务槽位切换：list / save / use（不破坏根目录单文件）
├── rollback-handoff.bat                   # 槽位历史回滚：按当前槽位查看或恢复 .handoff-history/<slot>/
├── quota-timer.bat                        # 纯本地 5 小时冷却计时备忘（仅读写 .relay-quota.json）
├── .agents/
│   └── skills/
│       └── dual-relay/
│           └── SKILL.md                   # Antigravity 技能文件（支持自然语言触发交接与省额分流提醒）
├── examples/                              # 真实交接与写回对照样例
├── outputs/                               # 超过 100 行的方案、草稿或报告放这里
│   └── .gitkeep
├── tests/
│   └── simulate-relay.ps1                 # 25 项端到端本地模拟测试套件
├── .github/workflows/ci.yml               # GitHub Actions Windows 自动模拟测试
├── .gitattributes                         # 强制 .bat 保持 CRLF，文档保持 LF
├── .gitignore
├── CHANGELOG.md
├── README.en.md                           # 英文说明文档
└── LICENSE
```

> 注：Antigravity 原生识别 `.agents/skills/`（同时也兼容旧目录名 `.agent/skills/`）。

---

## 快速开始（日常只需打开 `relay.bat`）

### 第 1 步：初始化底座
把本仓库文件放到你的 Google Drive 本地镜像目录（例如 `D:\workspace\my-project`），或者把 `.bat` 脚本拷进已有项目根目录，双击 **`relay.bat`** 后按 `[7]`（或直接双击 `init-dual-relay.bat`）：

* 自动创建所需目录和规则文件（已存在的文件默认跳过；需要重置可传 `--force`）。
* 同时把一条唤醒口令写入 Windows 剪贴板。

### 第 2 步：在 Antigravity 干活并交出接力棒
1. 用 Antigravity 打开该项目文件夹正常开发（会自动加载 `GEMINI.md` 和 `dual-relay` 技能）。
2. 纯方案脑暴、长文草稿或代码审阅优先切去 Gemini 端，把 Antigravity 额度留给编码和验证；需要切换或遇到限流时对 Antigravity 说：
   > **“保存当前进度，准备交接”**
3. Antigravity 会按 `文件路径:起始行-结束行` 格式更新本地 `HANDOFF.md`。

### 第 3 步：在 Gemini 接管并把回执写回本地
1. **接入上下文（两种方式任选）**：
   * **挂载了 Google Drive**：按 `Alt + Space` 呼出 Gemini 桌面端（或打开网页版），`Ctrl + V` 粘贴唤醒口令并关联云盘里的 `GEMINI.md` 和 `HANDOFF.md`。
   * **未挂载 Google Drive**：在 `relay.bat` 中按 `[1]`（或直接双击 `pack-prompt.bat`），流式读取并打包规则、回执、引用的小型 `outputs/*.md`（≤300 行）和代码切片（单切片上限 200 行，禁止路径穿越与重解析点），自动脱敏疑似密钥后复制到剪贴板，切到 Gemini 直接 `Ctrl + V` 发送即可。
2. Gemini 本轮结束时会在回复末尾给出更新后的 **`HANDOFF.md` 代码块**。
3. **写回本地（两种方式任选）**：
   * **手动写回**：点击复制代码块，在 `relay.bat` 按 `[2]`（或双击 `save-handoff.bat`）。
   * **自动监听写回**：切换前按 `[3]` 打开 `watch-handoff.bat`，点复制后自动校验并原子写回。
   * 两种方式均会按当前槽位在 `.handoff-history/<slot>/` 保留最近 10 份历史快照，并支持 `--git-commit` 仅提交 `HANDOFF.md`。
4. 等 Antigravity 额度恢复后，告诉它“回执已更新，继续”即可按标出的行号区间定向推进。

---

## 本地模拟测试

仓库内置了 **25 项端到端模拟测试**（覆盖编码/CRLF 体检、含空格中文与 `&` 路径传参、`--force` 重置、防误覆盖、打包提示词与跨槽位回执拦截、围栏剥离与 `File.Replace` 替换写入、槽位级历史与 `.handoff.bak` 隔离回滚、`--git-commit` 隔离与非 Git 降级、行号切片与 Windows Junction 重解析点拦截、紧贴中文密钥脱敏与 `--no-redact`、`relay.bat` 看板与实包水位一致性以及冷却计时全流程）：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\simulate-relay.ps1
```

---

## 目前已知的局限

1. **回执写回仍需经过剪贴板**：受限于 Windows 版 Gemini 桌面端和网页版无法直接修改本地硬盘文件，B 端结束工作后仍需点一下“复制”。
2. **上下文水位看板为本地估算值**：基于当前项目内文件字符换算，不读取 Antigravity 客户端私有进程数据或账号实际配额，仅作交接与瘦身参考。
3. **Google Drive 同步有几秒延迟**：使用 Drive 同步时建议保存后稍等几秒再让 Gemini 读取（或直接用 `pack-prompt.bat`）。
4. **仅限串行使用**：请勿在两个客户端同时编辑同一个文件。

---

## License

[MIT](./LICENSE)
