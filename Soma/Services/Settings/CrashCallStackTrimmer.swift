import Foundation

/// 超长 MetricKit 调用栈按线程裁剪：归因线程优先，其次含 App 帧的线程，最后其余线程。
enum CrashCallStackTrimmer {
    struct Frame: Equatable {
        var binaryName: String
        var binaryUUID: String
        var offset: UInt64
        var depth: Int

        var line: String {
            "\(depth) \(binaryName) +0x\(String(offset, radix: 16))"
        }
    }

    struct Thread: Equatable {
        var index: Int
        var isAttributed: Bool
        var frames: [Frame]
    }

    struct Selection: Equatable {
        var threads: [Thread]
        var omittedThreadCount: Int
        var omittedFrameCounts: [Int: Int]

        var hasAttribution: Bool {
            threads.contains(where: \.isAttributed)
        }
    }

    static let appBinaryPrefix = "Soma"
    private static let framesPerOtherThread = 40

    static func trim(_ raw: String, limit: Int) -> String {
        guard raw.count > limit else { return raw }
        guard let threads = parse(raw), !threads.isEmpty else {
            return headAndTail(raw, limit: limit)
        }
        let text = render(select(threads, budget: limit))
        return text.count > limit ? headAndTail(text, limit: limit) : text
    }

    static func parse(_ raw: String) -> [Thread]? {
        guard let root = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any],
              let stacks = root["callStacks"] as? [[String: Any]]
        else { return nil }
        return stacks.enumerated().map { index, stack in
            var frames: [Frame] = []
            var pending: [(node: [String: Any], depth: Int)] = ((stack["callStackRootFrames"] as? [[String: Any]]) ?? [])
                .reversed().map { ($0, 0) }
            while let (node, depth) = pending.popLast() {
                frames.append(Frame(
                    binaryName: node["binaryName"] as? String ?? "?",
                    binaryUUID: node["binaryUUID"] as? String ?? "?",
                    offset: (node["offsetIntoBinaryTextSegment"] as? NSNumber)?.uint64Value ?? 0,
                    depth: depth
                ))
                let children = (node["subFrames"] as? [[String: Any]]) ?? []
                pending.append(contentsOf: children.reversed().map { ($0, depth + 1) })
            }
            return Thread(index: index, isAttributed: stack["threadAttributed"] as? Bool ?? false, frames: frames)
        }
    }

    static func select(_ threads: [Thread], budget: Int) -> Selection {
        let ordered = threads.sorted { lhs, rhs in
            let left = priority(lhs), right = priority(rhs)
            return left == right ? lhs.index < rhs.index : left < right
        }
        var remaining = budget - 200
        var seenImages = Set<String>()
        var selection = Selection(threads: [], omittedThreadCount: 0, omittedFrameCounts: [:])
        for thread in ordered {
            let cap = thread.isAttributed ? thread.frames.count : min(thread.frames.count, framesPerOtherThread)
            var kept: [Frame] = []
            var cost = 40
            var images = Set<String>()
            for frame in thread.frames.prefix(cap) {
                var frameCost = frame.line.count + 1
                if !seenImages.contains(frame.binaryUUID), !images.contains(frame.binaryUUID) {
                    frameCost += frame.binaryName.count + frame.binaryUUID.count + 2
                }
                guard cost + frameCost <= remaining else { break }
                cost += frameCost
                images.insert(frame.binaryUUID)
                kept.append(frame)
            }
            // 非归因线程放不下完整片段时整体省略，避免只剩零散几帧。
            guard thread.isAttributed ? !kept.isEmpty || thread.frames.isEmpty : kept.count == cap && cost <= remaining else {
                selection.omittedThreadCount += 1
                continue
            }
            remaining -= cost
            seenImages.formUnion(images)
            var trimmed = thread
            trimmed.frames = kept
            selection.threads.append(trimmed)
            if kept.count < thread.frames.count {
                selection.omittedFrameCounts[thread.index] = thread.frames.count - kept.count
            }
        }
        return selection
    }

    private static func priority(_ thread: Thread) -> Int {
        if thread.isAttributed {
            return 0
        }
        return thread.frames.contains { $0.binaryName.hasPrefix(appBinaryPrefix) } ? 1 : 2
    }

    private static func render(_ selection: Selection) -> String {
        var lines: [String] = []
        if !selection.hasAttribution {
            lines.append("归因未知：系统未标记出错线程。")
        }
        var images: [String] = []
        var seen = Set<String>()
        for thread in selection.threads {
            lines.append("线程 \(thread.index)\(thread.isAttributed ? "（归因线程）" : "")")
            for frame in thread.frames {
                lines.append(frame.line)
                if seen.insert(frame.binaryUUID).inserted {
                    images.append("\(frame.binaryName) \(frame.binaryUUID)")
                }
            }
            if let omitted = selection.omittedFrameCounts[thread.index] {
                lines.append("…省略 \(omitted) 帧")
            }
        }
        if selection.omittedThreadCount > 0 {
            lines.append("…省略 \(selection.omittedThreadCount) 个线程")
        }
        return (lines + ["镜像 UUID"] + images).joined(separator: "\n")
    }

    static func headAndTail(_ text: String, limit: Int) -> String {
        guard text.count > limit else { return text }
        let marker = "\n…（已省略中间内容）…\n"
        let keep = max(0, limit - marker.count)
        return String(text.prefix(keep / 2)) + marker + String(text.suffix(keep - keep / 2))
    }
}
