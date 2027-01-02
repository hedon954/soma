# ADR 0175 · 澄清回答后继续完成原请求

- 状态：已采纳
- 日期：2027-01-02
- 版本：0.0.43
- 维护者：Soma maintainers
- 修订自：[ADR 0000](0000-origin-through-0.0.11.md)（受控提问的回答续接原请求）
- 后续修订：暂无
- 后续替代：暂无
- 上游依据：[PRD 088](../prd/088-coach-record-integrity-and-review.md)
- 下游落地：[Agent Tool 目录](../engineering/agent-tool-catalog.md)（澄清续接与 attach_original_media）、[ReAct 协议](../react-agent.md)（澄清续接）

## 背景

用户回答教练的提问后，新一轮丢失了原附件、原业务日和原工具范围。绑定 `create_exercise` 的选项执行一次就结束，原请求没有完成。

## 决策

1. 点选、自填和组合回答生成 `AgentTurnContinuation`，存入 `AgentJobContextSnapshot` 的可选字段。内容包括根 Turn、原始请求、历次问答、原附件引用、业务日与默认记录时间、原工具范围与 Skill、已完成写入。连续追问沿用同一个根，重试复制该信息。
2. 卡片内回答视为明确续接：沿用业务日、默认时间和工具范围，写入记录时带上原附件，备注保存原始请求加回答。原附件只保存引用，不复制到新消息。
3. 待回答问题之后紧接着从输入框发出的消息也附带续接，由模型判断是回答还是新话题。此时日期、备注和工具范围按新消息处理；只有模型传 `attach_original_media=true` 才继承原附件。链上出现过输入框消息后，后续追问保持这一非明确状态。
4. 续接内容作为单轮上下文发给模型，并说明原始请求的授权在本轮继续有效。
5. 选项默认不绑定 action。`create_exercise` 不再可绑定；升级前已展示的此类选项按普通回答续接。保留的绑定操作使用续接的默认时间和原附件。

## 未选择的方案

- 让同一 Turn 挂起等待回答：需要改动 Job 状态机和远程协议。
- 输入框消息一律继承：用户换话题时会带错附件并受旧白名单限制。

## 结果

续接内容随用户回答进入已配置模型，远程执行时经过 Soma Server。没有新的持久字段。

## 验证

`AgentTurnContinuationTests`、`Server/test/user-questions.test.ts`。
