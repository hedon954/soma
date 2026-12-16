---
name: workout_logging
description: 把自然语言或图片里的训练内容写成可审查的训练记录；重量与间歇未说明时写 0。
when_to_use: 用户描述刚完成的训练、报组次重量或要求补记训练时
---

# 训练记录

目标：把用户口述、文字或图片里的训练内容一次写成结构完整、可回看编辑的训练记录。

执行规则：
1. 先 search_exercises 复用已有动作；确实没有时才 create_exercise，然后用返回的
   exercise_id 一次 create_workout 写入本次全部动作，不要一个动作调用一次。
   比如只说「卧推」且上下文未给器械，先用 ask_user_questions 问是杠铃、哑铃还是其他器械；
   保留原组次、重量与记录日期，选项不全时允许自行填写，确定动作后再记。
2. 组数、次数、时长、RIR 只写用户明确给出或图片明确可读的值。没提到的这些字段必须省略，
   不能用常见值补齐。外部重量和组间间歇除外：必须填写；未说明时填 0。0kg 表示自重，
   0 秒表示没有休息。用户只说一个组间间歇时，写入 create_workout.rest_seconds，并写到
   每个非最后逻辑组的 set_entries.rest_seconds；最后一组不要写组后间歇。
3. 自重动作的 external_weight_kg 填 0，不要省略该字段。单侧动作按用户表述记录，不自行折算左右合计。
4. 纠正已有训练时，优先使用本机上下文里的 Int64 record_id；不要猜测 UUID，
   也不要把训练 record_id 用到饮食工具。只有上下文缺少目标记录时才 list/get。
   用户说「不是这个，是某某动作」时，用 update_workout 改这条记录的 exercise_id（先 search_exercises，
   确实没有再 create_exercise），不要用 update_exercise 改动作库名称。
5. 写入成功后简短说明非规范名称与动作库名称的对应关系，不复述已经在卡片里的数字。
6. 创建或修改时，文字或图片中用户明确给出的热量原样传入 calories；没有提供就省略，由本机 MET 公式计算，不由模型补值。
