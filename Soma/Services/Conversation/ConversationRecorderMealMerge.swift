import Foundation
import SwiftData

@MainActor
extension ConversationRecorder {
    /// ADR 0176：合并、删除来源和幂等回执在同一次保存中提交。
    static func mergeMeals(
        _ call: AgentToolCall,
        source: TypedAgentToolSource,
        in context: ModelContext,
        save: (ModelContext) throws -> Void = { try $0.save() }
    ) -> AgentToolResult {
        let arguments = call.arguments
        let sourceIDs = arguments.sourceRecordIDs ?? []
        guard let targetID = arguments.targetRecordID, (1 ... 10).contains(sourceIDs.count) else {
            return .failure("merge_meals 需要 target_record_id 和 1 到 10 个 source_record_ids。", code: "invalid_argument", field: "source_record_ids")
        }
        guard Set(sourceIDs + [targetID]).count == sourceIDs.count + 1 else {
            return .failure("要合并的记录不能重复。", code: "invalid_argument", field: "source_record_ids")
        }
        let requestedType = arguments.mealType.flatMap(MealType.init(rawValue:))
        if arguments.mealType != nil, requestedType == nil {
            return .failure("meal_type 必须是早餐、午餐、下午点心、晚餐或加餐。", code: "invalid_argument", field: "meal_type")
        }
        guard let target = meal(businessID: targetID, in: context) else {
            return .failure("没有找到饮食记录 \(targetID)，请重新查询。", code: "not_found", field: "target_record_id")
        }
        var sources: [MealEntry] = []
        for id in sourceIDs {
            guard let entry = meal(businessID: id, in: context) else {
                return .failure("没有找到饮食记录 \(id)，可能已经合并或删除，请重新查询。", code: "not_found", field: "source_record_ids")
            }
            sources.append(entry)
        }
        sources.sort { ($0.date, $0.businessID ?? 0) < ($1.date, $1.businessID ?? 0) }

        do {
            if context.hasChanges {
                try context.save()
            }
            var seen = Set<UUID>()
            let items = ([target] + sources).flatMap(\.itemsOrWholeMeal).map { item in
                var item = item
                if !seen.insert(item.id).inserted {
                    item.id = UUID()
                }
                return item
            }
            target.replaceItemsAndDeriveTotals(items)
            let title = arguments.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            target.title = title.isEmpty ? MealEntry.derivedTitle(for: items) : title
            target.mealType = requestedType ?? target.mealType
            target.date = source.explicitOccurredAt ?? target.date
            for entry in sources {
                target.mediaAttachments = RecordMergePolicy.mergedMedia(target.mediaAttachments, entry.mediaAttachments)
                target.notes = RecordMergePolicy.mergedText(target.notes, entry.notes)
                context.delete(entry)
            }
            try MealCoverageStore.setSkipped(false, meal: target.mealType, day: target.date, in: context, save: false)
            MealCardSnapshotStore.capture(target, turnID: source.turnID, replacingExisting: true, in: context)

            let known = MealNutritionTotals.derive(from: items).knownCalories
            let energy = target.calories.map { "约 \($0)kcal" } ?? known.map { "已知部分约 \($0)kcal" } ?? "营养尚未估算"
            let result = AgentToolResult.success(
                "已把 \(sources.count + 1) 条饮食合并为一条\(target.mealType.rawValue)：\(target.title)，\(energy)。\(AgentFacingRecordID.trailing(target.businessID))",
                data: mealResultData(target),
                recordRefs: [mealReference(target)],
                recordType: .meal
            )
            AgentMutationStore.commitInTransaction(call, turnID: source.turnID, result: result, in: context)
            try save(context)
            return result
        } catch {
            context.rollback()
            return .failure("饮食记录未合并，原记录保持不变，请重试。", code: "save_failed")
        }
    }
}
