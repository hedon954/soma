# ADR 0157 · 扩大上下文窗口并保持 Prefix Cache 的追加式去重

- 状态：已采纳
- 日期：2026-11-29
- 版本：未发布
- 修订自：
  - [ADR 0000](0000-origin-through-0.0.11.md)（滚动压缩门槛）
  - [ADR 0155](0155-fixed-system-prompts.md)（动态 User 注入与历史前缀）
- 下游落地：
  - [ReAct 协议](../react-agent.md)
  - [数据库结构与 ER 图](../engineering/database-schema.md)
  - [验收](../acceptance.md)

## 背景

主流多模态模型上下文窗口已普遍从 256k 起步，原先的 `30 轮 / 30,000 tokens` 滚动压缩门槛过早把近期对话与工具回执压入摘要。同时，每轮 `coach_user_prompt.md` 都会完整重复注入教练人格、9 项 Skill 目录和最多 2,800 字的本机业务快照；放大窗口后，重复样板会迅速膨胀历史 token，并污染旧轮次中的过时业务快照。

如果采用「回过头改写上一轮 `canonicalTurn`」的压缩方式，虽能缩小体积，但会在下一轮破坏上一轮在供应商侧已命中的 KV / Prefix Cache（特别是上一轮包含图片或多步工具回执时），显著推高未命中输入成本。

## 决策

1. **窗口门槛提升**：`ConversationContextProjection` 默认保留最近最多 `100` 个完整来回、估算历史文本上限 `200,000 tokens`；超出任一门槛再触发 Loop 前滚动压缩，仍保持完整 Turn 边界与最新单轮不切半。
2. **追加式前缀去重（不改写历史帧）**：
   - 已完成的 `canonicalTurn` 保持逐字节不变，确保第 `N` 轮发送的 `[system, Turn 1 ... Turn N-1]` 前缀与第 `N-1` 轮完全一致，最大化 Prefix Cache 命中率。
   - 本机与远程执行在构建第 `N` 轮 `coach_user_prompt.md` 时共用 `AgentPromptPrefixDeduplicator`：仅扫描本轮实际以 canonical 帧进入请求的历史消息，记录其中最近一次输出的教练人格、Skill 目录与本机业务快照正文（忽略 `observed_at` 时间戳，兼容历史旧格式）。
   - 若本轮对应片段与前文最近一次一致，则在当前轮用简短沿用占位替代；一旦人格、选中 Skill 或本机业务记录发生变化，或最早输出该片段的历史轮因滚动压缩 / 画面窗口淘汰 / 卡片编辑退出 canonical 前缀，则本轮自动重新输出完整片段。
   - `composePersistentContext` 用 `[执行前本机业务快照 observed_at=...]` 与 `[/本机业务快照]` 明确界定业务快照正文，将 `[TURN]`、可信时间、场馆位置上下文与营养成分表识别放在快照边界之外，保证每轮时点与识别证据不被去重误删。

## 未选择的方案

- **完成后改写上一轮 `canonicalTurn` 去掉样板**：会令第 `N` 轮在第 `N-1` 轮起点即发生 Prefix Cache 失效，每次都要按未缓存全价重算上一轮图片与工具结果。
- **把人格和 Skill 移回 `system` 消息**：违背 [ADR 0155](0155-fixed-system-prompts.md) 保持 `system` 静态无参数的约束。

## 结果

单会话可在更长周期内保留完整原始对话与工具调用链；常规连续追问的当轮未命中输入从 ~4,000+ 字降到 ~200 字，同时保持历史前缀 100% 字节稳定，兼顾长上下文保真与低 API 成本。
