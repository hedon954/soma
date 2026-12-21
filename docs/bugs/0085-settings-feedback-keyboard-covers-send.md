# BUG 0085 · 设置页反馈附图后键盘遮住发送

- 状态：已修复，真机中文输入法待复验
- 发现日期：2026-12-21
- 影响范围：设置页通用反馈
- 修订自：[BUG 0079](0079-feedback-composer-visibility-and-success.md)（设置页反馈发送前的键盘避让）
- 上游依据：[PRD 087](../prd/087-coach-reply-tables-composer-and-record-corrections.md)
- 下游落地：暂无

## 症状

设置页反馈附图并输入文字后，键盘升起，发送按钮不可见。中文九宫格候选栏会进一步压缩可视高度。对应 [#41](https://github.com/hedon954/soma/issues/41)。

## 根因

BUG 0079 处理了逐回复反馈的滚动和设置页发送成功后的复位。设置页反馈嵌在 `Form` 底部，附图后编辑器变高，键盘出现时没有把发送按钮滚进键盘上方。

## 修复

设置页在反馈获得焦点、键盘高度变化或编辑器长高时，把反馈编辑器底部滚到键盘上方，并保持输入焦点。

## 回归门禁

- 自动化测试：`FeedbackComposerUITests.testSettingsFeedbackKeepsSendVisibleWithAttachmentAndKeyboard` 在浅色和深色下附图、聚焦并输入多行后，断言发送按钮可点且位于键盘上方。
- 手工验收：真机中文九宫格输入，候选栏高度变化时仍能直接发送。

## 验证

模拟器浅色和深色 UI 回归通过。真机中文输入法待复验。
