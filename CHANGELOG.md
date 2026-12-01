# Changelog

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
