# BUG 0078 · 训练关联动作缺少受力标注

- 上游依据：[PRD 082](../archive/0.0.37/prd/082-coach-progress-reliability.md)、[PRD 083](../archive/0.0.38/prd/083-coach-input-and-training-metadata.md)、[ADR 0154](../archive/0.0.38/adr/0154-exercise-muscle-map-ids.md)

## 症状

训练详情只绘制轮廓，分享海报的受力图也没有高亮。

## 根因

创建工具只保存名称、完成方式和侧别。没有内置目录条目的动作缺少训练详情与分享汇总依赖的肌群数据。

## 修复

创建动作使用受力块 ID，按主要和辅助两组校验后保存。训练详情和分享读取关联动作的受力标注。

## 回归门禁

回归覆盖非法、重复及缺失 ID、旧工具请求恢复，以及动作保存后重新读取与受力图投影。
