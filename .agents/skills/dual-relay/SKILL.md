---
name: dual-relay
description: 当用户提到“交接”、“切客户端”、“额度不够”、“限流”、“保存进度”或“接着上次做”时触发，用于在 Antigravity 与 Gemini 桌面端/网页版之间同步任务状态。
---

# 双端接力执行规范 (Dual-Relay Skill)

## 场景 A：从 Antigravity 交给 Gemini（桌面端或网页版）
当用户要求保存进度、切换客户端，或提到 5 小时配额即将耗尽时，按以下顺序执行：

1. **整理当前进展**：梳理本轮修改过的文件、已经确认的结论和还没做完的步骤；如果有超过 100 行的方案或长草稿，先单独保存到 `outputs/YYYYMMDD-主题.md`。
2. **覆盖更新 `HANDOFF.md`**：直接覆写根目录的 `HANDOFF.md`（总行数控制在 80 行以内，保留所有标准字段，`最后执行端` 填 `Antigravity 桌面端`）。
3. **附上唤醒口令**：在回复末尾输出下面这段固定格式的提示词代码块，方便用户直接复制粘贴到 `Alt + Space` 呼出的 Gemini 桌面端或 Gemini 网页版中：

```text
请通过 @Google Drive 读取共享项目目录中的 `GEMINI.md` 和 `HANDOFF.md`（如果回执里提到了 `outputs/` 下的文件，也一并读取；如果没有挂载 Drive，我将直接上传这两个文件）。请按 `GEMINI.md` 的约定，从 `HANDOFF.md` 的“下一步要做的事”接着推进。本轮结束时，请在回复最后附带一份更新后的完整 `HANDOFF.md` Markdown 代码块，方便我写回本地。
```

## 场景 B：从 Gemini 切回 Antigravity
当用户表示“回执已更新，继续”或类似指令时：
1. 先读取根目录最新的 `HANDOFF.md` 以及其中引用的 `outputs/` 文件。
2. 用 2 到 3 句话向用户复述当前接管的进度和接下来要做的事，确认清楚后直接继续执行。
