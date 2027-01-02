# Soma ReAct Agent 运行时与上下文管理

- 后续修订：[ADR 0182](adr/0182-coach-web-search.md)（联网搜索）
- 后续修订：[ADR 0181](adr/0181-training-day-index.md)（训练日索引）
- 后续修订：[ADR 0179](adr/0179-coach-correction-memory.md)（教练记忆）
- 后续修订：[ADR 0176](adr/0176-model-judged-intent.md)（移除跨 Turn 去重与关键词回补）
- 后续修订：[ADR 0175](adr/0175-clarification-continuation.md)（澄清续接）
- 后续修订：[ADR 0174](adr/0174-expanded-sectioned-coach-context.md)（业务快照分段去重）
- 后续修订：[ADR 0000](adr/0000-origin-through-0.0.11.md)（100 轮 / 200k 上下文窗口、追加式 Prefix Cache 去重、超限自动减半恢复，以及压缩窗口内历史画面留在原消息上）
- 后续修订：[ADR 0152](archive/0.0.37/adr/0152-coach-progress-reliability.md)（完整视频门槛与本机部分保存检查点恢复）
- 后续修订：[ADR 0000](adr/0000-origin-through-0.0.11.md)（完整视频输入、受控提问与确定性按钮承接）
- 关联协议：[Agent Job 与远程执行协议](engineering/agent-job-protocol.md) · [Agent Tool 目录](engineering/agent-tool-catalog.md) · [LLM 提示词来源](engineering/prompt-source-catalog.md) · [训练领域模型与运行时协议](engineering/training-domain-model.md)

本文只描述当前生效的 ReAct 运行时、Prefix Cache 保持机制、上下文滚动压缩与超限自愈、固定本地 Tool 协议以及可观测事件投影。

---

## 一、整体架构与基本 ReAct 机制

Soma 的教练对话采用 **OpenAI-compatible 原生流式 Tool Calling**，不要求模型输出自定义决策 JSON；业务数据库（SwiftData）、API Key 与全部业务工具始终留在设备上。

```mermaid
flowchart TD
    Input["用户输入（文字 / 图片 / 视频）"]
    Persist["1. 主线程原子落盘<br/>CoachMessage + MediaAttachment + TrustedTurnContext<br/>+ AgentJob + jobQueued Event"]
    Project["2. 上下文投影与滚动压缩<br/>ConversationContextProjection（100 轮 / 200k tokens + 水位）"]
    Compact["ConversationCompactionMiddleware<br/>生成结构化摘要并发出 .compaction 事件"]
    Envelope["3. 构建版本化模型输入（本机 / 远程共用）<br/>AgentPromptPrefixDeduplicator → AgentModelInputEnvelope v3"]

    Input --> Persist --> Project
    Project -->|"存在移出窗口的旧轮"| Compact --> Envelope
    Project -->|"窗口内全部保留"| Envelope

    subgraph loop["4. 流式 ReAct Loop（默认最多 100 步）"]
        direction TB
        Step["Step N: 流式调用 LLM<br/>（messages + 固定 tools Schema）"]
        Delta["文本 delta 实时流转<br/>主线程内存合批更新 UI"]
        Overflow["ModelRequestLimitClassifier +<br/>AgentReactiveOverflowPolicy<br/>减半压缩 / 裁减并持久化水位（最多 4 次）"]
        ToolExec["本机顺序执行确定性 Tool<br/>AgentMutationReceipt 幂等去重<br/>追加 role: tool（及 read_session_media）"]
        Checkpoint["落盘 AgentLoopCheckpoint"]
        AskCheck{"ask_user_questions<br/>调用成功？"}

        Step -.->|"流式增量"| Delta
        Step -->|"命中 Token / 媒体超限"| Overflow --> Step
        Step -->|"返回 tool_calls"| ToolExec --> Checkpoint --> AskCheck
        AskCheck -->|"否，进入下一步"| Step
    end

    Finalize["5. 终态收口与可审查沉淀<br/>保存 AgentCanonicalTurn（供后续轮逐字节复用）+ 终态 Event"]
    CoachUI["教练页投影<br/>文本卡 / 工具操作卡 / 压缩结果卡 / 受控提问卡"]
    TraceUI["开发者 Trace<br/>AgentTrace + Span 详情（含压缩请求与用量）"]

    Envelope --> Step
    Step -->|"输出最终自然语言回复"| Finalize
    AskCheck -->|"是，结束本轮推理"| Finalize
    Finalize --> CoachUI
    Finalize --> TraceUI
```

### 1.1 持久 Job 与双执行后端

- **先落盘后执行**：用户发送消息后，先原子写入用户 Turn、媒体引用、上下文快照、`AgentJob`、预绑定回复消息和 `jobQueued` Event。模型尚未返回任何 token 时，聊天气泡与排队状态已持久化可见。
- **双后端统一边界（`AgentExecutionBackend`）**：
  - **Local Direct（默认）**：由设备上的 `SwiftOpenAI 4.5.0` 直连用户配置的 OpenAI-compatible 接口完成流式请求与 SSE 解析；本地运行拥有约 45 秒后台租约，每个 ReAct step 边界落盘检查点，到期前转为 `waitingForForeground`。
  - **Optional Remote Worker**：需用户显式开启；设备将版本化 `AgentModelInputEnvelope` 和短期媒体以匿名设备身份提交至 `Server/` 持久 Worker。服务器不能访问 SwiftData 或 Keychain，遇到工具调用时发出 `tool_request` 并进入 `waitingForDevice`，待设备恢复后在本地校验 Schema、执行工具并幂等回传 `tool_result`。
- **缺 Key 暂存补偿**：本机标准档未配置 API Key 时，消息照常落盘并进入暂存，首次遇到时打开「LLM 配置」，配置恢复后按发送顺序自动补偿消费。

```mermaid
sequenceDiagram
    autonumber
    participant Device as iOS 设备（SwiftData / Keychain / 本地 Tool）
    participant Server as 可选 Soma Server（持久 Worker）
    participant LLM as LLM API

    Device->>Server: 幂等提交 AgentJob（AgentModelInputEnvelope + 短期媒体）
    loop 远程推理步骤（App 挂起时可持续）
        Server->>LLM: 流式请求（messages + 固定 tools Schema）
        LLM-->>Server: SSE 文本增量 / tool_calls
        Server-->>Device: 推送语义 AgentEvent（持久化事件流）
        opt 模型请求执行业务 Tool
            Server-->>Device: 追加 tool_request，Job 进入 waitingForDevice
            Note over Device: 设备恢复前台后校验固定 Schema<br/>在本地 SwiftData 执行工具并记录幂等回执
            Device->>Server: 幂等回传 tool_result
        end
    end
    Server-->>Device: 终态 Event（completed / failed / cancelled）
    Note over Device: 设备保存 AgentCanonicalTurn 并完成最终投影
```

### 1.2 单轮 ReAct 执行与检查点

- **循环上限与超时档位**：单轮最多执行 `maxSteps` 步（默认 `100`，高级设置可改）。每步按文字、图片、视频三种媒体档位分别施加首字时间（TTFT）、流空闲与循环总时限；仅首个非空文本或 `tool_calls` delta 计作响应，HTTP headers、heartbeat 与 `reasoning_content` 不计入响应。
- **思考链隔离**：模型返回的 `reasoning_content` 当前不展示、不持久化，也不参与工具执行。
- **瞬态重试与视频门槛**：步骤内瞬态网络/服务端错误按 `1s / 2s / 4s` 退避重试 3 次，保持当前媒体模式不变。完整视频只在模型能力确认支持时发送；能力不支持或被供应商明确拒绝且尚无输出时，保留原媒体并引导切换模型，不做静默关键帧降级。
- **确定性检查点恢复**：
  - 每次模型步或工具批边界保存 `AgentLoopCheckpoint`（包含 `initialInput`、`route`、已完成工具批次与结果）。
  - 恢复时复用同一条回复消息，不递增 `attemptNumber`，丢弃中断步骤的半截文本（不续接半条 SSE），从下一步继续执行；无有效检查点或用户手动重试时才开启新的 Attempt。
  - 若同一批并行调用中已有训练/饮食记录保存成功，另一项独立创建遇到可重试的保存错误，Job 会落检查点等待用户重试，复用已有成功记录卡，只继续未保存的调用。

---

## 二、消息装配与 Prefix Cache 最大化

长会话的延迟与 API 费用主要由输入前缀的 **KV / Prefix Cache 命中率** 决定。只要请求前缀与前一次调用逐字节一致，供应商即可复用已计算的注意力状态，只按未命中增量计费与推理。Soma 在**同轮多步**与**跨轮追问**两个维度都围绕「前缀严格只增不改」设计。

### 2.1 `messages` 帧结构与缓存边界

`AgentModelInputBuilder.build(...)` 构造出本机与远程共用的 `AgentModelInputEnvelope`（Schema v3），消息按「跨轮稳定前缀 → 同轮只追加区」严格分段：

```mermaid
flowchart TD
    subgraph cross_turn["跨轮稳定前缀（逐字节不变 → 跨轮命中 Prefix Cache）"]
        direction TB
        M0["[0] system<br/>固定静态系统提示词（无动态参数，ADR 0155）"]
        M1["[1?] user（按需）<br/>较早历史摘要（8 节结构化交接，仅在存在移出旧轮时出现）"]
        M2["[2..k] 窗口内已完成历史（Turn 1 .. Turn N-1）<br/>逐字节复用不可变 canonicalTurn（含原历史媒体与原生 tool 往返）"]
        M0 --> M1 --> M2
    end

    subgraph same_turn["本轮严格只追加区（同轮多步命中 Prefix Cache）"]
        direction TB
        CurUser["[k+1] user（本轮 Turn N）<br/>经追加式去重后的教练人格 + 可信上下文/业务快照 + Skill + 用户输入 + 本轮媒体"]
        Asst1["[k+2] assistant<br/>Step 1 文本（可空）+ 原生 tool_calls"]
        Tool1["[k+3] tool<br/>对应 tool_call_id 的确定性结果（顺序追加）"]
        Media1["[k+4?] user（按需）<br/>调用 read_session_media 后追加载入的历史原图帧"]
        Asst2["[k+5] assistant<br/>Step 2 推理或最终自然语言回复"]
        CurUser --> Asst1 --> Tool1 --> Media1 --> Asst2
    end

    M2 --> CurUser
```

### 2.2 同轮（Same-Turn）Prefix Cache 保护

1. **静态 `system` 与冻结 `tools`**：`system` 提示词不含日期、用户状态或动态计数；`tools` 列表与 JSON Schema 在 Loop 开始时依据当前快捷按钮确定并冻结，整轮所有步保持完全一致的顺序和定义。
2. **严格只追加（Append-Only）**：每完成一步 `assistant(tool_calls)` 与设备端 `role: tool` 执行，只在 `messages` 末尾追加新消息，绝不回头修改 `[0..k+1]` 或之前步骤的工具回执。
3. **检查点冻结首帧**：中断续跑直接还原 `checkpoint.initialInput` 与 `checkpoint.route`，避免重算当前时间戳或业务快照导致同轮续跑前缀失配。

### 2.3 跨轮（Cross-Turn）Prefix Cache 保护

跨轮命中面临三个天然破坏源：**事后改写旧消息**、**每轮重复大段样板**、**历史图片随本轮是否发图反复开关**。Soma 分别用三项机制消除它们：

```mermaid
flowchart LR
    subgraph history["已落盘历史（绝不回写修改）"]
        direction TB
        H1["Turn 1..N-1 的 canonicalMessages<br/>原样保留完整人格 / Skill / 业务快照 / 历史媒体"]
    end

    Scan["AgentPromptPrefixDeduplicator<br/>仅扫描当前进入请求的 canonical 历史<br/>提取最近一次完整人格 / Skill / 业务快照正文<br/>（忽略 observed_at 时间戳）"]

    Check{"本轮 Turn N 对应区块<br/>与前文最近一次完全一致？"}

    Placeholder["仅在 Turn N 输出单行沿用占位<br/>（前文 Turn 1..N-1 零字节改动）"]
    FullEmit["在 Turn N 重新输出完整区块<br/>（内容变化或旧输出轮已移出窗口时自动触发）"]
    AlwaysKeep["[TURN] / 权威本地时间 / 场馆位置 / 营养表识别<br/>始终留在快照边界外，每轮完整保留"]

    H1 --> Scan --> Check
    Check -->|"一致"| Placeholder
    Check -->|"变更或已退出前缀"| FullEmit
    Placeholder --> Out["组装 Turn N 的 user 消息"]
    FullEmit --> Out
    AlwaysKeep --> Out
```

1. **不可变 `canonicalTurn` 逐字节复用**
   - 每轮正常结束后，将本轮实际发送的原生消息序列（`user` → `assistant(tool_calls)` → `tool` → 最终 `assistant`）连同 `sourceFingerprint` 持久化为 `AgentCanonicalTurn`。
   - 只要该轮用户输入、助手回复和卡片手动修订未被修改，且附带的 `mediaIDs` 一致，后续所有轮次直接原样拼回 `canonicalMessages`，**绝不回过头编辑已完成轮次的正文**。
   - 若某轮因卡片编辑、媒体裁减或旧数据缺失导致指纹/媒体列表变化，才退回到基于摘要文案重建历史帧。
2. **追加式样板去重（`AgentPromptPrefixDeduplicator`）**
   - 本机与远程执行共用同一确定性去重器，覆盖 `## 用户教练人格`、`[执行前本机业务快照 observed_at=...][/本机业务快照]` 内的业务快照正文，以及 `## 本轮 Skill`。
   - 业务快照按 `【快照·段名】` 分段，逐段比较；未变的段写「（沿用前文）」，消失的段写「（已清空）」。
   - 常规连续追问的当轮未命中样板大幅缩减，同时保持 `[system, Turn 1 .. Turn N-1]` 前缀 100% 逐字节稳定。
3. **历史媒体留在原消息，不抖动前缀（[ADR 0000](adr/0000-origin-through-0.0.11.md)）**
   - 压缩窗口内的历史图片与视频默认持续附着在原 `canonicalTurn` 上，**无论本轮是否自带新附件**，也不再做固定 12 张前置截断，消除「发图 → 追问 → 再发图」引起的前缀缓存抖动。
   - 业务记录的媒体归属由 `AgentToolMediaAttribution` 硬隔离，创建/更新记录时只归属本轮新附件，绝不误把历史旧图挂到新记录上。

---

## 三、上下文窗口、滚动压缩与超限自愈

```mermaid
flowchart TD
    Start["准备本轮请求前<br/>ConversationContextProjection"]
    Window{"超出 100 轮 / 200k tokens<br/>或命中持久化 forcedEvicted 水位？"}
    Pass["直接保留全部窗口历史"]

    subgraph compact_flow["Loop 前滚动压缩（ConversationCompactionMiddleware）"]
        direction TB
        EmitStart["发出 .compaction Span（.running）<br/>教练页实时显示「正在压缩更早对话…」"]
        Diff{"已有摘要前缀指纹<br/>完全匹配？"}
        Extend["增量更新：已有摘要 + 新增移出轮<br/>（单批 ≤ 40k tokens）"]
        Rebuild["从原文全量重建<br/>（单轮超 12k 字留首 8k + 尾 3.6k）"]
        Tier{"小模型档已启用？"}
        Small["尝试 .small 模型<br/>两段式核对 + 8 节中文摘要"]
        Standard["回退 .standard 标准模型"]
        Deterministic["兜底本地有界确定性摘要"]
        Extract["剥离 analysis 草稿，提取 summary 正文<br/>（上限 6,000 字）"]
        SaveSummary["落盘 ConversationCompactionSummary<br/>发出 .compaction 终态 Span（含入参 / 模型 / 用量）"]

        EmitStart --> Diff
        Diff -->|"是"| Extend --> Tier
        Diff -->|"否"| Rebuild --> Tier
        Tier -->|"是"| Small
        Tier -->|"否"| Standard
        Small -->|"失败或校验不通过"| Standard
        Standard -->|"失败或校验不通过"| Deterministic
        Small -->|"通过"| Extract
        Standard -->|"通过"| Extract
        Deterministic --> SaveSummary
        Extract --> SaveSummary
    end

    CallLLM["发起 ReAct 模型请求"]
    ErrCheck{"供应商返回明确超限错误？<br/>（单轮最多自动重试 4 次）"}
    MediaPrune["媒体 / 请求体超限（.mediaLimit）<br/>裁减前一半历史媒体像素<br/>写入 prunedMediaTurnIDs 水位<br/>发出 .compaction 媒体裁减卡片"]
    ContextHalve["上下文 / Token 超限（.contextLength）<br/>将前一半窗口历史写入 forcedEvictedTurnIDs<br/>立即重新执行滚动压缩"]
    Done["正常进入流式响应与工具循环"]

    Start --> Window
    Window -->|"否"| Pass --> CallLLM
    Window -->|"是"| EmitStart
    SaveSummary --> CallLLM
    CallLLM --> ErrCheck
    ErrCheck -->|"否"| Done
    ErrCheck -->|"是：多媒体超限"| MediaPrune --> CallLLM
    ErrCheck -->|"是：Token 超限"| ContextHalve --> EmitStart
```

### 3.1 默认软窗口与边界规则

`ConversationContextProjection` 在每轮 Loop 开始前计算历史投影：

- **默认窗口**：最近最多 **`100` 个完整来回**，且估算历史文本总计不超过 **`200,000 tokens`**。
- **完整边界**：只按完整 Turn 切分，不切半单轮；最新一轮即使单轮估算超预算也不会被切半。
- **持久化水位优先**：若本会话曾触发过响应式超限恢复，`forcedEvictedTurnIDs` 之前的全部历史轮次强制归入 `evictedExchanges`，`prunedMediaTurnIDs` 标记的轮次不再回传历史媒体像素。

### 3.2 滚动压缩机制（`ConversationCompactionMiddleware`）

当 `evictedExchanges` 非空且摘要覆盖指纹（`ConversationSummaryCoverage`）与已存摘要不一致时，在 Loop 前执行滚动压缩：

- **增量与重建判定**：仅当已存摘要的 `(turnIDs, fingerprints)` 严格等于新 `evictedExchanges` 的前导子序列且摘要非空时，才基于「已有摘要 + 新增移出轮次」增量更新；若历史消息被编辑/删除或窗口回退，则从原文全量重建。
- **分批与长度约束（`ConversationSummarySource`）**：
  - 单批最多 `40,000` 估算 tokens；单条超 `12,000` 字的历史轮次保留前 `8,000` 字与后 `3,600` 字并标注截断提示。
  - 最终落盘摘要上限 `6,000` 字符（仅对提取后的正式摘要正文计数）。
- **两段式核对 + 8 节结构化提示词**：
  - 模板位于 `Soma/Resources/Prompts/conversation_summary_system_prompt.md` 与 `conversation_summary_user_prompt.md`，内置「禁止调用工具、禁止把摘要当对话回复」的双重护栏。
  - 要求模型先在 `<analysis>...</analysis>` 内按时间线逐项核对事实与用户纠错，再输出 8 节 `<summary>...</summary>` 中文交接摘要：
    1. 用户目标与近期诉求
    2. 身体、伤病与长期限制
    3. 用户纠错与偏好修订
    4. 已确认的业务记录与引用（保留日期与 `record_id`）
    5. 未附带像素的历史媒体线索（保留日期、`turn_id` 与图片序号，供 `read_session_media` 重读）
    6. 关键讨论结论与已采纳建议
    7. 未完事项与待跟进问题
    8. 紧邻当前对话的续接点
  - `ConversationSummarySource.extractSummary(from:)` 确定性剥离 `<analysis>` 草稿、提取 `<summary>` 正文，兼容未闭合 `<summary>` 或无标签小模型输出，并拒绝仅输出半截 `<analysis>` 的截断响应。
- **三层模型降级**：
  1. 若「设置」启用小模型档（`ai.isTierEnabled(.small)`），优先调用 `.small`；
  2. 未启用、请求失败或输出未通过规范化校验时，回退至 `.standard` 标准模型；
  3. 仍失败时，使用本地有界确定性摘要（`.deterministic`）兜底，保证主对话不被压缩阻断。

### 3.3 响应式超限自愈（Token 超限 & 多媒体超限）

不同供应商/模型的实际上下文窗口与多模态配额差异很大，静态预算无法覆盖所有模型。当请求模型 API 返回明确的超限错误时，`ModelRequestLimitClassifier` 与 `AgentReactiveOverflowPolicy` 自动恢复（单轮最多 **`4` 次**）：

| 供应商错误类型 | 识别信号示例 | 自动恢复动作 | 持久化水位 |
| --- | --- | --- | --- |
| **多媒体数量 / 请求体超限**（`.mediaLimit`） | `too many images`、`image limit`、HTTP `413` 等（且存在历史媒体） | 裁掉**前一半**历史媒体轮次的像素，保留文字与 `SessionMediaIndex` 线索供 `read_session_media` 按需重读 | `prunedMediaTurnIDs` |
| **上下文 / Token 超限**（`.contextLength`） | `context_length_exceeded`、`maximum context length`、`prompt_too_long` 等 | 将**前一半**窗口内历史轮次强制移出窗口并立即重跑滚动压缩 | `forcedEvictedTurnIDs` |

恢复后清除旧 `checkpoint.initialInput` 并用缩小后的上下文重新发起请求；水位写入 `ConversationCompactionSummary.coverage`，后续轮次稳定沿用，避免反复触碰同一上限。

### 3.4 一等压缩事件、教练页卡片与日志跳转

- 每次实际触发滚动摘要（`.summary`）或历史媒体裁减（`.mediaPrune`），均以稳定 `operationID` 发出 `AgentTraceSpanKind.compaction` 事件，按 `.running → .succeeded / .cancelled / .failed` 原位更新，同步落盘到 `PersistentAgentEvent` 与 `AgentTrace`。
- 压缩请求调用 `completeTextPromptDetailed` 记录完整的 `[SYSTEM]` / `[USER]` 请求输入、提取后的摘要正文、实际执行的 `provider/model` 与 `prompt / completion / total` token 用量到该 `.compaction` Span。
- 教练页通过独立的 `AgentCompactionCardView`（不并入工具折叠组）展示：
  - 压缩进行中实时显示触发原因与整理范围；
  - 完成后默认收起为一行摘要，点击展开可审查触发条件、覆盖轮数、剩余保留轮数、模型档位、耗时与结构化摘要正文；
  - 卡片右侧提供与回复区一致的执行日志图标按钮，点击直达该次压缩对应的 `AgentTraceSpanDetailView`（`调用详情`），可审查完整入参、模型与 token 用量。

---

## 四、Skills、快捷按钮与固定本地 Tool 协议

### 4.1 渐进式 Skills 与输入框快捷按钮

- **渐进式披露**：未选快捷按钮时，Prompt 仅暴露内置/自定义 Skill 的 `name`、`description` 与 `when_to_use` 元数据；模型按需调用本机只读 `load_skill` 加载完整 Markdown，形成独立 `.skill` Span。内置 9 项 Skill 支持本地 override 与用户自定义：训练记录、记录饮食、动作分析、体态分析、健身房分析、用户健身计划制定、运动趋势分析、运动量分析、运动热量估算。
- **快捷按钮收口**：输入框上方快捷按钮为本机可增删改配置（JSON 存 UserDefaults，默认可见「记录饮食」「训练记录」「近期分析」，最多显示 6 个）。选中带 Skill 的快捷按钮后，首轮直接注入完整 Markdown 与收口上下文，省略其他 Skill 目录，并将 API `tools` 列表收口为该按钮白名单与当前协议的交集（始终保留 `ask_user_questions` 与 `read_session_media`）。Skill 只描述专业方法，不能突破固定 Tool Schema 扩权。

### 4.2 37 个单一职责固定 Tool

工具名称、描述与参数 Schema 由 Runtime 固定，通过 API 原生 `tools` 参数注册，绝不暴露数据库句柄、API Key 或本地文件路径：

- **动作（5）**：`search_exercises`、`create_exercise`、`update_exercise`、`archive_exercise`、`merge_exercises`
- **训练（5）**：`list_workouts`、`get_workout`、`create_workout`、`update_workout`、`delete_workout`
- **饮食（5）**：`list_meals`、`get_meal`、`create_meal`、`update_meal`、`delete_meal`
- **身体（5）**：`list_body_entries`、`get_body_entry`、`create_body_entry`、`update_body`、`delete_body_entry`
- **计划与日程（8）**：`list_programs`、`get_program`、`create_program`、`update_program`、`archive_program`、`delete_program`、`start_program`、`propose_training_schedule`（仅返回草稿，不直接写 `TrainingSchedule`）
- **健身房（2）**：`update_gym`、`switch_gym`
- **能量与日账（2）**：`record_energy_context`、`get_daily_energy`（明确请求时读取当日进展日账，见 [ADR 0153](archive/0.0.37/adr/0153-agent-daily-energy-read.md)）
- **代理与交互（5）**：`load_skill`、`read_session_media`（本机直连按需重读已压缩或未附带像素的同会话历史图片）、`ask_user_questions`、`record_performance_analysis`、`submit_feedback`

完整参数、版本号与出入契约见 [Agent Tool 目录](engineering/agent-tool-catalog.md) 与 [训练领域模型与运行时协议](engineering/training-domain-model.md)。

### 4.3 数据真实性、校验与安全不变量

- **参数自修复而非崩溃**：已知工具遇到参数类型错误时，无单位数字字符串可按注册 Schema 安全归一化；仍不合法时必须先形成原生 `assistant / tool` 配对，返回带稳定 `code / field / expected / retryable` 的 `invalid_tool_arguments` 让模型在下一步修正。
- **幂等与防重复**：同一 Turn 内的相同成功写入由包含最终 `occurred_at` 与业务 ID 的 `AgentMutationReceipt`（`pending → committed`）保证只执行一次；失败回执不阻挡同键重试；跨 Turn 是否重复由模型判断；已成功写入的数据不因后续最终回复失败而回滚。
- **受控提问（`ask_user_questions`）**：调用成功后立即结束本轮推理，在教练页渲染固定问题、选项与自定义输入。普通单选选项可绑定完整确定性工具参数，点击后通过本机确定性 Job 直接落盘；带 `selection` 的多题卡片改为逐题点选后一次发送。同会话发送新消息后旧问题自动收起失效。
- **可信时间冻结**：Session 保存 `businessDate` 与 IANA 时区；Job 创建时冻结原始发送时间、`TrustedTurnContext` 与 `defaultOccurredAt`。业务创建/更新省略 `occurred_at` 时复用该稳定默认值，保证排队、跨午夜和人工重试仍记录真实原始时间。
- **缺省即为空**：用户未提供的重量、间歇、时长、评分等字段一律保存为 `nil`，不用常见值补齐；删除工具仅支持明确指定单条 `record_id`；不提供账户、云同步或任意代码执行工具。

---

## 五、Trace、Span、Event 投影与诊断日志

每次远程/本地 Attempt 对应一条完整 `AgentTrace`（成功、失败、取消均落盘）；执行中的每次状态跃迁都是一条带递增序号的 `PersistentAgentEvent`，并由主线程确定性 reducer 同时投影到教练页卡片与开发者 Trace：

```mermaid
flowchart LR
    Stream["运行时统一事件流<br/>PersistentAgentEvent（有序 sequence）"]
    Reducer["@MainActor 确定性 Reducer<br/>PersistentAgentEventProjection<br/>（流式文本内存合批落盘）"]

    subgraph chat["教练页投影（CoachMessage.turnItems）"]
        direction TB
        C1["文本卡（按 itemID 合并增量）"]
        C2["工具 / Skill 操作折叠组 + 业务记录卡"]
        C3["独立压缩结果卡（不并入工具组，直达调用详情）"]
        C4["受控提问卡 / 错误提示卡"]
    end

    subgraph trace["开发者 Trace（AgentTrace.spans）"]
        direction TB
        T1["model / skill / tool / compaction / output"]
        T2["完整入参、输出、耗时、provider/model 与 Token 用量<br/>（严禁保存 API Key / Authorization / 媒体 Base64）"]
    end

    Stream --> Reducer
    Reducer --> chat
    Reducer --> trace
```

### 5.1 五类 Span 与统一事件流

| Span 类型 | 覆盖内容 | 聊天页投影 |
| --- | --- | --- |
| `model` | 模型步骤开始、流式文本 delta、完成/失败、token 用量 | 文本卡与阶段活动指示（首段正文出现后隐藏重复「正在处理请求…」） |
| `skill` | Skill 准备、加载、完成/失败及自定义标记 | 操作卡（纳入连续工具操作折叠组） |
| `tool` | 工具准备、执行、`waitingForDevice`、结果、写入与去重状态 | 操作卡与可编辑业务记录卡 |
| `compaction` | 滚动摘要与历史媒体裁减（`.running → .succeeded / .cancelled / .failed`、入参/输出/模型/用量） | 独立可展开的压缩结果卡（不并入工具组），支持直达调用详情 |
| `output` | 媒体准备、上下文投影、最终回复、失败或取消 | 终态收口或错误提示卡 |

### 5.2 确定性 Reducer 与并发边界

- **按稳定键原位更新**：同一 `itemID` 的文本 delta 合并到同一文字卡；操作卡之后的续接文本创建新卡而不回填旧卡；`skill` / `tool` / `compaction` 优先按 `operationID`（如原生 `toolCallID`）原位推进阶段：`preparing → running → completed / failed / cancelled`（远程工具交接含 `waitingForDevice`）。
- **主线程唯一写投影**：Event 投影与流式 chunk 回调严格限定在 `@MainActor` 执行，文字 delta 在内存中合批后再落盘 SwiftData，DEBUG 下入口断言主 actor 隔离（见 [BUG 0024](bugs/0024-streaming-cross-actor-swiftdata-crash.md)）。
- **隐私与诊断**：Trace 与本机滚动诊断日志（`DiagnosticsLogStore`）严禁保存 API Key、`Authorization` 头或媒体 Base64；退出重进聊天时按持久化 Event 顺序完整重放。

---

## 六、核心代码地图

| 模块 | 关键文件 |
| --- | --- |
| ReAct 循环与步骤重试 | `Soma/Services/Conversation/ReActAgent.swift`、`AIService+ReActLoop.swift`、`AIServiceAgentPreparation.swift`、`AgentStepRetryPolicy.swift`、`AgentStreamingToolCall.swift`、`AgentStreamWorker.swift` |
| 模型输入与 Prefix Cache 去重 | `Soma/Services/Conversation/AgentModelInput.swift`、`AgentPromptPrefixDeduplicator.swift`、`ConversationRemoteModelInput.swift` |
| 上下文窗口、滚动压缩与超限自愈 | `Soma/Services/Conversation/ConversationContextProjection.swift`、`ConversationSummarySource.swift`、`ConversationCompactionMiddleware.swift`、`AgentReactiveOverflowPolicy.swift`、`ModelRequestLimitClassifier.swift`、`AgentCompactionPresentation.swift` |
| 压缩提示词模板 | `Soma/Resources/Prompts/conversation_summary_system_prompt.md`、`conversation_summary_user_prompt.md` |
| 固定 Tool Schema 与本地执行 | `Soma/Services/Conversation/AgentToolName.swift`、`AgentToolJSONSchema.swift`、`AgentToolExposurePolicy.swift`、`ConversationRecorder.swift` |
| Skills 与快捷按钮 | `Soma/Services/Settings/AgentSkillRegistry.swift`、`AgentInputShortcut.swift` |
| 持久 Job、Event 与远程 Backend | `Soma/Models/AgentJob.swift`、`AgentTrace.swift`、`AgentTurnItem.swift`、`CoachMessage.swift`、`Soma/Services/Conversation/ConversationProcessingService.swift`、`RemoteAgentClient.swift`、`Server/` |
| 教练页与 Trace 详情 UI | `Soma/Views/CoachView.swift`、`AgentTurnTranscript.swift`、`AgentCompactionCardView.swift`、`AgentTraceSpanDetailView.swift`、`AgentTraceStyle.swift` |
| 诊断日志与崩溃复盘 | `Soma/Services/Settings/DiagnosticsLogStore.swift`、`CrashDiagnosticsCoordinator.swift` |

---

## 七、0.0.43 运行时补充

- `AgentTurnContinuation` 随 Job 快照保存澄清链，作为单轮上下文注入；明确续接继承业务日、工具范围和原附件（ADR 0175）。
- 本机不再用关键词或阈值判断意图；默认业务日为会话业务日，教练对话固定使用标准模型，窗口外图片由 `read_session_media` 按需读取（ADR 0176）。
- 教练记忆目录作为独立上下文段注入，`CoachMemoryStore` 负责校验与持久化（ADR 0179）。
- `TrainingDayIndexScheduler` 独立于 `AgentJob` 在后台生成训练日索引（ADR 0181）。
- `web_search` 在 `executeAgentTool` 中异步执行；未授权时以提问结果结束本轮，授权选择由本机写入后续接（ADR 0182）。
- 今天对照的训练类型由 `TrainingDayComparison.resolve` 解析，教练经 `save_training_arrangement` 与 `create_workout` 的 `day_type` 写入（ADR 0181）。
