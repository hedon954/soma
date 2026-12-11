@testable import Soma
import XCTest

/// ADR 0046 / ADR 0161：动作建议一步到位，全量动作库多级模糊匹配，合并规则本地确定、不为缺失历史编造数值。
final class ExerciseInputSuggestionBuilderTests: XCTestCase {
    private let benchID = UUID()
    private let inclineID = UUID()
    private let archivedID = UUID()

    func testSuggestionMergesExerciseAndLatestCapacityInOneRow() {
        let draft = ExerciseQuickRecordDraft(
            exerciseID: benchID,
            exerciseName: "卧推",
            setEntries: [WorkoutSetEvidence(reps: 8, externalWeightKG: 60)],
            restSeconds: 90,
            durationMinutes: nil
        )
        let suggestions = ExerciseInputSuggestionBuilder.suggestions(
            query: "卧推",
            exercises: exercises(),
            recentCapacities: [
                capacity(benchID, day: 1, text: "50kg × 10 × 3组"),
                capacity(benchID, day: 5, text: "60kg × 8 × 4组", draft: draft)
            ]
        )

        XCTAssertEqual(suggestions.count, 2)
        let bench = try? XCTUnwrap(suggestions.first { $0.id == benchID })
        XCTAssertEqual(bench?.recentSummary, "60kg × 8 × 4组")
        XCTAssertEqual(bench?.draftText, "卧推：60kg × 8 × 4组")
        XCTAssertEqual(bench?.recordDraft, draft)
    }

    func testSuggestionWithoutHistoryOnlyGivesExerciseName() {
        let suggestions = ExerciseInputSuggestionBuilder.suggestions(
            query: "上斜",
            exercises: exercises(),
            recentCapacities: []
        )

        XCTAssertEqual(suggestions.map(\.draftText), ["上斜卧推"])
        XCTAssertNil(suggestions.first?.recentSummary)
        XCTAssertNil(suggestions.first?.recentDate)
    }

    func testEmptyCapacityTextIsIgnored() {
        let suggestions = ExerciseInputSuggestionBuilder.suggestions(
            query: "卧推",
            exercises: exercises(),
            recentCapacities: [
                capacity(benchID, day: 1, text: "50kg × 10 × 3组"),
                capacity(benchID, day: 9, text: "")
            ]
        )

        XCTAssertEqual(
            suggestions.first { $0.id == benchID }?.recentSummary,
            "50kg × 10 × 3组"
        )
    }

    func testArchivedExercisesAndEmptyQueryProduceNoSuggestions() {
        XCTAssertTrue(
            ExerciseInputSuggestionBuilder.suggestions(
                query: "已归档",
                exercises: exercises(),
                recentCapacities: []
            ).isEmpty
        )
        XCTAssertTrue(
            ExerciseInputSuggestionBuilder.suggestions(
                query: "   ",
                exercises: exercises(),
                recentCapacities: []
            ).isEmpty
        )
    }

    func testPrefixMatchesAndRecentHistoryRankFirstWithinLimit() {
        let names = (0 ..< 8).map { index in
            ExerciseInputSuggestionBuilder.ExerciseInput(
                id: UUID(),
                name: "颈前推举\(index)"
            )
        }
        let prefixMatch = ExerciseInputSuggestionBuilder.ExerciseInput(
            id: UUID(),
            name: "推举优先"
        )

        let suggestions = ExerciseInputSuggestionBuilder.suggestions(
            query: "推举",
            exercises: names + [prefixMatch],
            recentCapacities: []
        )

        XCTAssertEqual(suggestions.count, ExerciseInputSuggestionBuilder.defaultLimit)
        XCTAssertEqual(suggestions.first?.id, prefixMatch.id)
    }

    func testFuzzyMatchingSupportsAliasesMultiTokenWhitespaceAndCJKSubsequence() {
        let library: [ExerciseInputSuggestionBuilder.ExerciseInput] = [
            .init(id: UUID(), name: "上斜哑铃卧推", aliases: ["上斜哑铃推胸"]),
            .init(id: UUID(), name: "罗马尼亚硬拉", aliases: ["RDL"]),
            .init(id: UUID(), name: "坐姿绳索划船", aliases: ["坐姿划船"]),
            .init(id: UUID(), name: "杠铃 深蹲", aliases: ["杠铃后蹲"]),
            .init(id: UUID(), name: "Barbell Curl")
        ]

        // 省略中间器械词（中文有序子序列）
        let omittedMiddle = ExerciseInputSuggestionBuilder.suggestions(
            query: "上斜卧推",
            exercises: library,
            recentCapacities: []
        )
        XCTAssertEqual(omittedMiddle.map(\.exerciseName), ["上斜哑铃卧推"])

        // 英文缩写别名
        let alias = ExerciseInputSuggestionBuilder.suggestions(
            query: "rdl",
            exercises: library,
            recentCapacities: []
        )
        XCTAssertEqual(alias.map(\.exerciseName), ["罗马尼亚硬拉"])

        // 空格多词乱序
        let multiToken = ExerciseInputSuggestionBuilder.suggestions(
            query: "哑铃 上斜",
            exercises: library,
            recentCapacities: []
        )
        XCTAssertEqual(multiToken.map(\.exerciseName), ["上斜哑铃卧推"])

        // 忽略空格差异
        let collapsedSpace = ExerciseInputSuggestionBuilder.suggestions(
            query: "杠铃深蹲",
            exercises: library,
            recentCapacities: []
        )
        XCTAssertEqual(collapsedSpace.map(\.exerciseName), ["杠铃 深蹲"])

        // 纯短英文不做噪音子序列匹配（"ab" 不应误匹配 "Barbell Curl"）
        let shortAscii = ExerciseInputSuggestionBuilder.suggestions(
            query: "ab",
            exercises: library,
            recentCapacities: []
        )
        XCTAssertTrue(shortAscii.isEmpty)
    }

    func testNewerPlaceholderSummaryDoesNotHideOlderCapacity() {
        let suggestions = ExerciseInputSuggestionBuilder.suggestions(
            query: "卧推",
            exercises: exercises(),
            recentCapacities: [
                capacity(benchID, day: 9, text: "尚无完成数据"),
                capacity(benchID, day: 3, text: "60kg 8×4组")
            ]
        )

        XCTAssertEqual(
            suggestions.first { $0.id == benchID }?.recentSummary,
            "60kg 8×4组"
        )
        XCTAssertEqual(
            suggestions.first { $0.id == benchID }?.draftText,
            "卧推：60kg 8×4组"
        )
    }

    func testComposerSummaryCollapsesRestJitterKindDifferencesAndSupportsTwoSidedAndDuration() {
        // 1. 逐组休息计时抖动 + 未展示的 warmup/working 差异仍收成一段
        let jitteredSets = [
            WorkoutSetEvidence(kind: .warmup, reps: 8, externalWeightKG: 60, restSeconds: 58),
            WorkoutSetEvidence(kind: .working, reps: 8, externalWeightKG: 60, restSeconds: 63),
            WorkoutSetEvidence(kind: .working, reps: 8, externalWeightKG: 60, restSeconds: 61),
            WorkoutSetEvidence(kind: .working, reps: 8, externalWeightKG: 60, restSeconds: nil)
        ]
        XCTAssertEqual(
            ExerciseSuggestionHistory.composerSummary(
                evidence: jitteredSets,
                fallbackRestSeconds: nil
            ),
            .init(text: "60kg 8×4组", hasConcreteValues: true)
        )

        // 2. 全部非末组间歇一致时保留间歇文案
        let uniformRestSets = [
            WorkoutSetEvidence(reps: 8, externalWeightKG: 60, restSeconds: 90),
            WorkoutSetEvidence(reps: 8, externalWeightKG: 60, restSeconds: 90),
            WorkoutSetEvidence(reps: 8, externalWeightKG: 60, restSeconds: nil)
        ]
        XCTAssertEqual(
            ExerciseSuggestionHistory.composerSummary(
                evidence: uniformRestSets,
                fallbackRestSeconds: nil
            ),
            .init(text: "60kg 8×3组 间歇90s", hasConcreteValues: true)
        )

        // 3. 左右各做：换侧与组间间歇各自抖动时合并成一段；一致时都保留
        let noisyEachSide = [
            WorkoutSetEvidence(logicalSetIndex: 1, side: .left, reps: 8, externalWeightKG: 10, restSeconds: 14),
            WorkoutSetEvidence(logicalSetIndex: 1, side: .right, reps: 8, externalWeightKG: 10, restSeconds: 62),
            WorkoutSetEvidence(logicalSetIndex: 2, side: .left, reps: 8, externalWeightKG: 10, restSeconds: 17),
            WorkoutSetEvidence(logicalSetIndex: 2, side: .right, reps: 8, externalWeightKG: 10, restSeconds: 59),
            WorkoutSetEvidence(logicalSetIndex: 3, side: .left, reps: 8, externalWeightKG: 10, restSeconds: 15),
            WorkoutSetEvidence(logicalSetIndex: 3, side: .right, reps: 8, externalWeightKG: 10, restSeconds: nil)
        ]
        XCTAssertEqual(
            ExerciseSuggestionHistory.composerSummary(
                evidence: noisyEachSide,
                fallbackRestSeconds: nil
            ),
            .init(text: "左右分别 10kg 每侧8×3组", hasConcreteValues: true)
        )

        let uniformEachSide = [
            WorkoutSetEvidence(logicalSetIndex: 1, side: .left, reps: 8, externalWeightKG: 10, restSeconds: 15),
            WorkoutSetEvidence(logicalSetIndex: 1, side: .right, reps: 8, externalWeightKG: 10, restSeconds: 60),
            WorkoutSetEvidence(logicalSetIndex: 2, side: .left, reps: 8, externalWeightKG: 10, restSeconds: 15),
            WorkoutSetEvidence(logicalSetIndex: 2, side: .right, reps: 8, externalWeightKG: 10, restSeconds: nil)
        ]
        XCTAssertEqual(
            ExerciseSuggestionHistory.composerSummary(
                evidence: uniformEachSide,
                fallbackRestSeconds: nil
            ),
            .init(text: "左右分别 10kg 每侧8×2组 换侧15s 间歇60s", hasConcreteValues: true)
        )

        // 4. 纯时长有氧记录
        XCTAssertEqual(
            ExerciseSuggestionHistory.composerSummary(
                evidence: [],
                fallbackRestSeconds: nil,
                durationMinutes: 30
            ),
            .init(text: "30分钟", hasConcreteValues: true)
        )
    }

    func testLatestCapacitiesPrefersOlderConcreteRecordOverNewerSetsOnlyRecord() {
        let exerciseID = UUID()
        let variedRest = (0 ..< 4).map { index in
            WorkoutSetEvidence(reps: 8, externalWeightKG: 60, restSeconds: 60 + index)
        }

        let capacities = ExerciseSuggestionHistory.latestCapacities(
            activeExerciseIDs: [exerciseID],
            facts: [
                ExerciseSuggestionHistory.TrainingFact(
                    exerciseID: exerciseID,
                    exerciseName: "卧推",
                    date: Date(timeIntervalSince1970: 900),
                    evidence: [WorkoutSetEvidence(), WorkoutSetEvidence(), WorkoutSetEvidence()],
                    fallbackRestSeconds: nil,
                    durationMinutes: nil,
                    isMaterializedRecord: true
                ),
                ExerciseSuggestionHistory.TrainingFact(
                    exerciseID: exerciseID,
                    exerciseName: "卧推",
                    date: Date(timeIntervalSince1970: 100),
                    evidence: variedRest,
                    fallbackRestSeconds: nil,
                    durationMinutes: nil,
                    isMaterializedRecord: true
                )
            ]
        )

        XCTAssertEqual(capacities.map(\.text), ["60kg 8×4组"])
        XCTAssertEqual(capacities.first?.recordDraft?.setEntries.count, 4)
        XCTAssertEqual(
            capacities.first?.recordDraft?.setEntries.map(\.restSeconds),
            [60, 61, 62, 63]
        )
    }

    func testSameInputProducesSameOrder() {
        let capacities = [
            capacity(benchID, day: 3, text: "60kg × 8 × 4组"),
            capacity(inclineID, day: 7, text: "40kg × 10 × 3组")
        ]
        let first = ExerciseInputSuggestionBuilder.suggestions(
            query: "卧推",
            exercises: exercises(),
            recentCapacities: capacities
        )
        let second = ExerciseInputSuggestionBuilder.suggestions(
            query: "卧推",
            exercises: exercises(),
            recentCapacities: capacities
        )

        XCTAssertEqual(first, second)
        // 精确命中优先于更近的训练历史，保证「输入什么就先看到什么」。
        XCTAssertEqual(first.map(\.id), [benchID, inclineID])
    }

    private func exercises() -> [ExerciseInputSuggestionBuilder.ExerciseInput] {
        [
            .init(id: benchID, name: "卧推"),
            .init(id: inclineID, name: "上斜卧推"),
            .init(id: archivedID, name: "已归档卧推", isArchived: true)
        ]
    }

    private func capacity(
        _ exerciseID: UUID,
        day: Int,
        text: String,
        draft: ExerciseQuickRecordDraft? = nil
    ) -> ExerciseInputSuggestionBuilder.RecentCapacityInput {
        ExerciseInputSuggestionBuilder.RecentCapacityInput(
            exerciseID: exerciseID,
            date: Date(timeIntervalSince1970: Double(day) * 86400),
            text: text,
            recordDraft: draft
        )
    }
}
