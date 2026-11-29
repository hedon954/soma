import Foundation

enum ReActAgentPrompt {
    static let system = SomaPrompt.text("coach_system_prompt")

    static func user(
        text: String,
        context: String,
        imageCount: Int,
        hasVideo: Bool,
        directVideoCount: Int = 0,
        imageAttachmentCount: Int? = nil,
        videoAttachmentCount: Int? = nil,
        historicalImageCount: Int = 0,
        historicalVideoCount: Int = 0,
        unattachedSessionMediaSummary: String? = nil,
        history: [AgentConversationExchange] = [],
        configuration: AgentPromptConfiguration
    ) -> String {
        if configuration.scene == .performanceReview {
            return text
        }

        let skills: String
        if let selected = configuration.skills.first(where: { $0.id == configuration.selectedSkillID }) {
            skills = "选中 Skill：\(selected.name ?? selected.id)\n\n\(selected.content)"
        } else {
            let catalog = configuration.skills.map {
                "- name: \($0.id)\n  description: \($0.description ?? "")\n  when_to_use: \($0.whenToUse ?? "")"
            }.joined(separator: "\n")
            skills = catalog.isEmpty ? "无可用 Skill。" : catalog
        }

        var mediaLines: [String] = []
        let hasCurrent = (imageAttachmentCount ?? imageCount) > 0 || (videoAttachmentCount ?? 0) > 0 || hasVideo
        if !hasCurrent {
            if historicalImageCount > 0 || historicalVideoCount > 0 {
                mediaLines.append("本轮无新上传附件。")
                mediaLines.append(
                    "本次请求的更早历史消息中已附带原画面：\(historicalImageCount) 张图片、\(historicalVideoCount) 个视频，可直接重新查看这些原图或视频回答。"
                )
            } else {
                mediaLines.append("本轮无新上传附件，本次请求的历史消息中也未附带画面像素。")
            }
        } else {
            let originalImages = imageAttachmentCount ?? imageCount
            let originalVideos = videoAttachmentCount ?? (hasVideo ? 1 : 0)
            mediaLines.append("原始附件：\(originalImages) 张图片、\(originalVideos) 个视频。")
            mediaLines.append("当前请求实际提供：\(imageCount) 张图片、\(directVideoCount) 个完整视频。")
            if historicalImageCount > 0 || historicalVideoCount > 0 {
                mediaLines.append("更早历史消息中另附带原画面：\(historicalImageCount) 张图片、\(historicalVideoCount) 个视频。")
            }
        }
        if let unattached = unattachedSessionMediaSummary?.trimmingCharacters(in: .whitespacesAndNewlines),
           !unattached.isEmpty
        {
            let canReadSessionMedia = configuration.tools.contains { $0.name == .readSessionMedia }
            let header = canReadSessionMedia
                ? "会话内未附带像素的更早图片回合（需要查看或核对原图细节时，可按 turn_id 调用读取历史图片工具）："
                : "会话内未附带像素的更早图片回合："
            mediaLines.append(header + "\n" + unattached)
        }
        let media = mediaLines.joined(separator: "\n")
        let normalizedContext = context.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawPersona = configuration.coachPersona ?? "沿用本次任务已冻结的偏好。"
        let rawContext = normalizedContext.isEmpty ? "无本机上下文。" : normalizedContext
        let deduped = AgentPromptPrefixDeduplicator.deduplicate(
            persona: rawPersona,
            context: rawContext,
            skills: skills,
            against: history
        )
        return SomaPrompt.text("coach_user_prompt", [
            "persona": deduped.persona,
            "context": deduped.context,
            "skills": deduped.skills,
            "text": text.isEmpty ? "无文字。" : text,
            "media": media
        ])
    }

    static func historicalUser(
        text: String,
        imageCount: Int,
        imageAttachmentCount: Int,
        videoAttachmentCount: Int,
        canReferenceImagesAsRecentGymTurn: Bool = false
    ) -> String {
        let mediaReference = if canReferenceImagesAsRecentGymTurn {
            """

            这条是当前输入紧邻的上一轮，原始图片可供本轮健身房写入引用。
            """
        } else {
            ""
        }
        let index = HistoricalMediaSelectionPolicy.imagePositionIndex(count: imageAttachmentCount)
            .map { $0 + "\n" } ?? ""
        return """
        历史用户输入：
        \(text.isEmpty ? "无文字。" : text)

        该轮原始附件：\(imageAttachmentCount) 张图片、\(videoAttachmentCount) 个视频；
        \(index)本次随 Session 上下文重新提供图片 \(imageCount) 张；视频以完整文件附件为准。
        本次附带的画面按图片位置索引读取。没有附带像素的画面，只能沿用该轮回复或摘要里已经写明的内容。
        \(mediaReference)
        """
    }
}
