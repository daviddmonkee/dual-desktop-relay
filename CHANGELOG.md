# Changelog

## [v0.5.0] - 2026-12-02

### Fixed & Improved
- **彻底解决跨槽回执与备份串槽**：`GEMINI.md` / `slot.bat` 模板新增可选 `目标槽位` 字段；`save-handoff.bat` 与 `watch-handoff.bat` 写回时校验声明槽位与当前激活槽位一致（`--ignore-slot` 可强制写入），并将 `.handoff.bak` 按槽位隔离存入 `.handoff-history/<slot>/.handoff.bak`，`rollback-handoff.bat` 绝不误恢复其他槽位的备份。
- **真正原子替换写入**：`Write-AtomicUtf8File` 在目标已存在时优先调用 `[IO.File]::Replace(...)`（Win32 `ReplaceFileW`），避免先删后移产生空窗期。
- **统一看板与打包预览口径**：`pack-prompt.bat` 新增 `--preview` 只读模式并检查根目录规则文件的重解析点；`relay.bat status` 直接调用 `--preview` 展示精确水位，同时保护单行 ≤4000 字符流式读取。
- **加固脱敏规则**：`pack-prompt.bat` 支持紧贴中文的 GitHub Token 与 `github_pat_` 脱敏，PEM 私钥改用同类型标记与有界匹配防跨段吞噬和正则回溯。
- **25 项模拟测试与文档对齐**：`tests/simulate-relay.ps1` 扩充至 25 项（新增跨槽拦截、紧贴中文脱敏与看板水位一致、Windows Junction 重解析点真实拦截测试），修正中英文 README 表述细节。

## [v0.4.0] - 2026-12-02

### Added
- `relay.bat`: 新增统一总控入口与纯本地上下文水位看板（展示当前槽位、协议底座与回执估算 Token、打包预算进度条、历史快照数与本地冷却状态），支持 `status --no-pause` 与数字菜单一键触发全部工具（看板设计灵感致谢 `elviscjn-cjn/antigravity-context-viewer`，采用纯本地零侵入实现）。
- `pack-prompt.bat` 敏感信息自动脱敏：默认本地识别 `AIza...`、`sk-...`、`ghp_...`、`AKIA...` 与私钥块并替换为 `[REDACTED_SECRET]`（支持 `--no-redact` 关闭）。
- 槽位级历史快照隔离：`save-handoff.bat`、`watch-handoff.bat` 与 `rollback-handoff.bat` 按当前激活槽位隔离读写 `.handoff-history/<slot>/`，切换槽位后回滚绝不串槽。

### Changed
- 批处理安全传参升级：全部 8 个 `.bat` 改为 `shift` + `RELAY_TMP` 逐参数环境变量传递，彻底修复含 `&`、引号和 `!` 特殊字符路径的 CMD 解析截断问题，并修复 `init-dual-relay.bat` 识别 `"--force"`。
- `pack-prompt.bat` 改用 `StreamReader` 流式按行读取 `outputs/*.md` 与代码切片，避免整份加载超大文件进入内存。
- `save-handoff.bat`、`watch-handoff.bat`、`rollback-handoff.bat`、`slot.bat` 写入 `HANDOFF.md` 改为先落盘临时文件 `.handoff.tmp.*` 再原子替换。
- `tests/simulate-relay.ps1` 扩充至 22 项，新增槽位历史隔离、密钥脱敏与 `--no-redact`、含 `&` 路径传参及 `relay.bat status` 测试，同步更新双语 README。

## [v0.3.1] - 2026-12-01

### Fixed
- `rollback-handoff.bat`: 修复仅剩 `.handoff.bak` 时回滚前先覆盖自身备份导致恢复内容丢失的问题（改为先读入内存再备份）。
- `save-handoff.bat` / `watch-handoff.bat`:
  - 加强回执校验：必须以 `# 环境与任务回执` 或 `# HANDOFF` 开头、包含标准字段且拒绝 `pack-prompt.bat` 打包分隔符，防止误写打包提示词；
  - 历史快照采用 3 位递增序号保证同毫秒排序准确；
  - 修复非 Git 目录下 `--git-commit` 因 `ErrorActionPreference = "Stop"` 跳过提示的异常，并在 `git commit` 失败时清理残留暂存；
  - 拦截 `--from` 缺值。
- `pack-prompt.bat`: 新增重解析点（Symlink / Junction）路径穿越检查、`outputs/` 支持含空格与大小写 `.md` 且不误截 `.md.bak`、行号/预算安全解析与 `--out` 缺值拦截。
- `slot.bat`: 读取 `.handoff-slots\.current` 增加槽位名合法性校验防止越界，并保留初始化模板中的 Markdown 反引号。
- `init-dual-relay.bat` & 全量 `.bat`: 统一启用 `setlocal DisableDelayedExpansion` 防止 `!` 延迟扩展，修正初始化模板中的反引号与 `quota-timer.bat` 状态文案。
- `tests/simulate-relay.ps1`: 扩充至 18 项（新增 3 项回归测试），并同步更新中英文 README 合规边界说明。

## [v0.3.0] - 2026-12-01

### Added
- `quota-timer.bat`: 纯本地 5 小时冷却计时备忘器（仅读写 `.relay-quota.json`，不联网、不探测进程）。
- `pack-prompt.bat` 精确行号代码切片与预算估算：支持从 `HANDOFF.md` 解析 `` `path/to/file.ext:Start-End` ``（防路径穿越、单切片 200 行上限），并在打包时估算 Token 与支持 `--budget` 超预算提醒。
- 中英文 README 新增「合规与使用边界 / Compliance & Fair Use」章节，明确本项目纯本地文本操作的技术事实。

### Changed
- 升级 `GEMINI.md`、`.agents/skills/dual-relay/SKILL.md` 与 `init-dual-relay.bat`：细化双端省额分工边界（纯讨论/审阅/长文分流给 Gemini 端，编码与验证留给 Antigravity 端），支持按行号范围定向读取，减少整文件盲读消耗。
- `tests/simulate-relay.ps1` 扩充至 15 项端到端模拟测试，新增精确切片防穿越、Token 预算提醒与本地冷却计时测试。

## [v0.2.0] - 2026-12-01

### Added
- `pack-prompt.bat`: 无 Google Drive 场景下一键将 `GEMINI.md`、`HANDOFF.md` 及引用的小型 `outputs/*.md`（≤300 行）打包写入剪贴板或指定文件。
- `slot.bat`: 多任务槽位管理（`list` / `save` / `use` 与交互菜单），在 `.handoff-slots/` 下切换多支线任务而不破坏根目录单文件结构。
- `rollback-handoff.bat`: 配合 `.handoff-history/`（自动保留最近 10 份时间戳快照），支持列表查看与一键回滚任意历史版本。
- `--git-commit` 可选参数（`save-handoff.bat` / `watch-handoff.bat`）：仅通过 `git commit --only -m ... -- HANDOFF.md` 提交回执快照，不影响工作区其他未提交代码。
- `examples/`：补充 Antigravity 交出与 Gemini 回写对照样例。

### Changed
- `tests/simulate-relay.ps1` 扩充至 12 项端到端模拟测试，覆盖打包、多槽位防串台、历史回滚与 `--git-commit` 隔离提交。
- 同步更新 `README.md` 与 `README.en.md`。

## [v0.1.0] - 2026-12-01

### Added
- 初始发布精简三件套协议（`GEMINI.md`、`.agents/skills/dual-relay/SKILL.md`、`HANDOFF.md`）。
- 零依赖 Windows 双击工具：`init-dual-relay.bat`、`save-handoff.bat`、`watch-handoff.bat`。
- 8 项端到端模拟测试套件与 GitHub Actions `windows-latest` CI。
- 中英双语 README 与 `.gitattributes` 换行符保护。
