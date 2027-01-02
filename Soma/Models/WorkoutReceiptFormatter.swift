import Foundation

/// 给模型的训练回执：连续相同的组合并，并带上每组间歇。
enum WorkoutReceiptFormatter {
    struct Effort: Equatable {
        var side: WorkoutEffortSide
        var weight: Double?
        var reps: Int?
        var seconds: Int?
    }

    struct Run: Equatable {
        var efforts: [Effort]
        var count: Int
        var rest: Int?
        var sideRest: Int?
    }

    static func runs(_ entries: [WorkoutSetEvidence], fallbackRest: Int? = nil) -> [Run] {
        let groups = WorkoutRecordDraft(evidence: entries).groups
        var runs: [Run] = []
        for (index, group) in groups.enumerated() {
            let efforts = group.efforts.map {
                Effort(side: $0.side ?? .none, weight: $0.externalWeightKG, reps: $0.reps, seconds: $0.durationSeconds)
            }
            let isFinal = index == groups.count - 1
            let rest = isFinal ? nil : group.restPresentation.afterGroupSeconds ?? fallbackRest
            let sideRest = group.restPresentation.betweenSidesSeconds
            if let last = runs.indices.last, runs[last].efforts == efforts, runs[last].sideRest == sideRest,
               isFinal || runs[last].rest == rest
            {
                runs[last].count += 1
            } else {
                runs.append(Run(efforts: efforts, count: 1, rest: rest, sideRest: sideRest))
            }
        }
        return runs
    }

    static func hasVariedRest(_ entries: [WorkoutSetEvidence]) -> Bool {
        Set(runs(entries).compactMap(\.rest)).count > 1
    }

    static func text(_ entries: [WorkoutSetEvidence], fallbackRest: Int? = nil) -> String {
        let runs = runs(entries, fallbackRest: fallbackRest)
        let showsRest = runs.contains { ($0.rest ?? 0) > 0 }
        return runs.map { run in
            var text = "\(run.count)组 \(body(run.efforts))"
            var rests: [String] = []
            if let side = run.sideRest, side > 0 {
                rests.append("换侧间歇\(side)秒")
            }
            if showsRest, let rest = run.rest {
                rests.append("间歇\(rest)秒")
            }
            if !rests.isEmpty {
                text += "（\(rests.joined(separator: "，"))）"
            }
            return text
        }.joined(separator: "；")
    }

    private static func body(_ efforts: [Effort]) -> String {
        if efforts.count == 2, value(efforts[0]) == value(efforts[1]) {
            return "每侧 " + value(efforts[0])
        }
        return efforts.map { effort in
            let side = switch effort.side {
            case .left: "左 "
            case .right: "右 "
            case .none: ""
            }
            return side + value(effort)
        }.joined(separator: "/")
    }

    private static func value(_ effort: Effort) -> String {
        let weight = effort.weight.map { $0 == 0 ? "自重" : "\($0.formatted(.number.precision(.fractionLength(0 ... 2))))kg" }
        let target = effort.reps.map { "\($0)次" } ?? effort.seconds.map { "\($0)秒" }
        return [weight, target].compactMap { $0 }.joined(separator: " × ")
    }
}
