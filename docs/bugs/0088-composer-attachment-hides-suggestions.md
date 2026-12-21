# BUG 0088 · 附图后输入区联想被附件条替换

- 状态：已修复
- 发现日期：2026-12-21
- 影响范围：教练输入区发送前上下文条
- 上游依据：[PRD 087](../prd/087-coach-reply-tables-composer-and-record-corrections.md)、[ADR 0166](../adr/0166-composer-attachment-and-suggestion-layers.md)
- 下游落地：暂无

## 症状

选择「记录饮食」并附图后，输入第二个食物的标品前缀时，只看到图片预览，看不到常吃标品联想。对应 [#39](https://github.com/hedon954/soma/issues/39)。

## 根因

`CoachComposerViews.resolvedContextStrip()` 在有附件时直接返回附件条，跳过当前草稿的联想建议。这是原先「同一时间最多一层内容上下文条，附件优先」的策略。

## 修复

按 ADR 0166 同时显示附件条和联想条。点选仍只替换末尾片段。

## 回归门禁

- 手工验收：无附件、有附件、去掉附件三条路径下，匹配前缀都能选中标品；点选只替换末尾片段；附件仍可预览和移除。
- 浅色和深色都检查。

## 验证

浅色和深色 UI 回归通过：附图后仍能选中「示例燕麦片」，去掉附件后联想仍在。
