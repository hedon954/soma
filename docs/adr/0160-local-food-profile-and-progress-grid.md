# ADR 0160 · 本地常吃标品档案、独立配图所有权与进展页入口归位

- 状态：已采纳
- 日期：2026-12-10
- 版本：0.0.40
- 维护者：Soma maintainers
- 修订自：[ADR 0000](0000-origin-through-0.0.11.md)（饮食营养档案持久化与进展页底部 3×2 资源网格入口）
- 后续修订：[ADR 0162](0162-food-profile-items-and-agent-write-guards.md)（饮食菜品直接引用 `food_profile_id`，营养由本机缩放；检索改为分词与中文子序列匹配）
- 后续修订：[ADR 0168](0168-food-profile-draft-session-supersession.md)（同规格标品确认卡在会话内只保留最新一张）
- 后续修订：[PRD 087](../prd/087-coach-reply-tables-composer-and-record-corrections.md)（跨轮纠正营养表后仍要给出标品确认卡；补充单份容量时沿用原卡或原档案）
- 后续替代：暂无
- 上游依据：[PRD 085](../prd/085-coach-history-and-async-assessment.md)
- 下游落地：[数据库结构与 ER 图](../engineering/database-schema.md)、[Agent Tool 目录](../engineering/agent-tool-catalog.md)、[BUG 0084](../bugs/0084-nutrition-correction-skips-profile-card.md)（跨轮纠正营养表后仍要给出标品确认卡）、[BUG 0089](../bugs/0089-food-profile-serving-creates-new-card.md)（补充单份容量时沿用原卡或原档案）、[BUG 0093](../bugs/0093-first-meal-skips-food-profile-cards.md)（同一餐首次记录多款包装食品时逐项推荐）

## 背景

用户在日常饮食记录中存在大量高频复购的包装食品与标准饮品（[#25](https://github.com/hedon954/soma/issues/25)）。仅靠每次重拍营养成分表存在三个痛点：重复拍摄摩擦高、同一款商品多次 AI 估算数值轻微漂移、以及 kJ/kcal 或份量折算容易出错。同时，进展页底部 3×2 资源网格中的「足迹」入口长期处于低频/闲置状态，而常吃标品需要一个与「健身房」「动作库」同级别的轻量审查入口。

## 决策

1. **轻量本地标品模型 `FoodProfile`**：
   - 新增 `@Model final class FoodProfile: BusinessIdentifiedModel` 并注册到 `SomaDataSchema`（个人与演示空间天然隔离）：
   - 保存规范商品名 `canonicalName`、规格/口味 `variantSpec`、别名 `aliasesData`、标示基准 `referenceAmount` + `referenceUnitRaw`（`g` / `mL` / `serving`）、可选单份克重 `servingGrams`、每基准可选能量/三大宏量（缺项严格保存为 `nil`）、可选条码 `barcode`、配图路径 `coverImagePath` 及附件 `mediaAttachmentsData`。
   - **严禁同名自动合并**：唯一标识键由 `(规范商品名, 规格/口味, 标示基准量, 基准单位)` 共同决定；同名但不同口味、容量或基准的商品各自独立建档。
2. **首次实拍配图独立所有权**：
   - 通过聊天拍照沉淀或从饮食详情一键保存为常吃标品时，自动将首次上传的实拍图在本地 `MediaStore` 中保存为**独立媒体副本**写入 `FoodProfile.coverImagePath` 与 `mediaAttachmentsData`，不与原 `MealEntry` 或 `CoachMessage` 共享删除生命周期；删除原餐食或原会话不影响标品配图，删除标品时同步清理其自有副本。
   - 纯文字建档无实拍图时 `coverImagePath = nil`，UI 回退语义占位图标；详情页支持查看原图、更换或清除配图。
3. **确定性缩放与历史快照隔离**：
   - `FoodProfileNutritionScaler` 统一按 `actualAmount / referenceAmount`（或经 `servingGrams` 换算 `serving ↔ g/mL`）确定性缩放；`kJ → kcal`（÷ 4.184）仅在入档时换算一次；未知宏量保持 `nil`，单位不可换算时返回 `nil` 不猜测。
   - 历史 `MealEntry` 保留当时写入的营养快照；更正或删除 `FoodProfile` 只影响之后的新引用，绝不回改历史餐食。
4. **Chat-first 工具、对话流一键确认推荐卡与进展页 3×2 入口归位**：
   - 新增固定工具 `search_food_profiles`（只读检索）、`propose_food_profile`（非写入推荐草稿，在对话流内生成单品一键确认卡，不混入同餐非标品，支持按 `source_turn_id` + `source_image_index` 跨轮定位原图）与 `update_food_profile`（仅更新已有标品的营养信息或直接复用历史原图更换封面，禁止 Agent 自行静默新建标品），iOS 与 Server 双端同步注册；检索与推荐流程收口至饮食分析 Skill，无 Skill 拍照记餐同样自动触发；当拍照记餐识别到尚未建档的标品时，教练直接在对话流弹出 `CoachFoodProfileDraftCard` 供用户一键「确认存为标品」（按钮采用柔和语义色风格，卡片订阅 `ModelContext.didSave` 保持状态实时同步），无需跳转饮食详情页；标品详情页支持点击封面直接从历史饮食/聊天照片或相册更换封面图，饮食详情页亦保留一键「存为常吃标品」入口。
   - 教练输入框支持常吃标品（绿色标签图标）与训练动作混排的句尾模糊联想（规范名、规格、别名及中文有序子序列匹配），点选仅局部替换句尾片段并填入标品名（同名多规格自动附括号规格消歧，绝不写入热量或宏量数字），发送后由饮食分析 Skill 按实际用量确定性缩放。
   - 在 `ProgressResourceLinks` 进展页底部 3×2 网格中**移除「足迹」界面入口并替换为「常吃标品」**（`.meal` 绿色语义色，与「健身房」「动作库」共同构成个人资产行）；底层 `CoachMessage.locationData`、`LocationContextService`、`FootprintsView` 与备份逻辑保持完整不删。

## 结果

- 高频常吃标品实现一次拍照沉淀、后续一句话精确缩放，且列表中自带首次实拍图一眼可辨。
- 进展页 3×2 网格形成清晰的「上排 3 项历史记录（全部训练 / 全部饮食 / 身体记录）+ 下排 3 项个人资产库（常吃标品 / 健身房 / 动作库）」对称层级，不新增独立 Tab，也不污染设置页。
- 未采用方案：把常吃标品入口塞进设置页（发现成本高，且与健身房/动作库的进展页归属割裂）；或直接引用原 `MealEntry` 图片路径（删餐后标品配图会失效）。
