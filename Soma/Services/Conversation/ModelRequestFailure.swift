import Foundation

/// 原始响应只在内存中参与分类；LocalizedError 不回显服务商内容。
struct ModelRequestFailure: LocalizedError {
    let statusCode: Int
    let responseMessage: String

    init(statusCode: Int, data: Data) {
        self.statusCode = statusCode
        let bounded = Data(data.prefix(4096))
        if let root = try? JSONSerialization.jsonObject(with: bounded) as? [String: Any] {
            let error = root["error"] as? [String: Any]
            let message = error?["message"] as? String
                ?? root["message"] as? String
                ?? root["error"] as? String ?? ""
            responseMessage = [error?["code"] as? String, message].compactMap { $0 }.joined(separator: " ")
        } else {
            responseMessage = String(data: bounded, encoding: .utf8) ?? ""
        }
    }

    var errorDescription: String? {
        AppErrorMessage.modelMessage(status: statusCode, response: responseMessage)
            ?? AppErrorOperation.model.fallback
    }
}

enum VideoInputRejection {
    static func isExplicit(_ error: Error) -> Bool {
        let signal = LLMOutageClassifier.signal(for: error)
        guard let status = signal.httpStatusCode, [400, 415, 422].contains(status),
              let description = signal.responseDescription?.lowercased() else { return false }
        let mentionsVideo = description.contains("video_url")
            || description.contains("video input") || description.contains("video is not supported")
            || description.contains("video content") || description.contains("不支持视频")
        let rejectsType = [
            "unknown variant", "unsupported", "not support", "doesn't support",
            "unrecognized", "not allowed", "unexpected", "invalid content type", "不支持"
        ].contains { description.contains($0) }
        return mentionsVideo && rejectsType
    }
}

enum ModelRequestLimitKind: Equatable, Sendable {
    case contextLength
    case mediaLimit
}

enum ModelRequestLimitClassifier {
    static func kind(
        for error: Error,
        hasHistoricalMedia: Bool
    ) -> ModelRequestLimitKind? {
        let signal = LLMOutageClassifier.signal(for: error)
        guard let status = signal.httpStatusCode,
              [400, 413, 422].contains(status)
        else {
            return nil
        }
        let description = (signal.responseDescription ?? "").lowercased()
        if isExplicitMediaLimit(description) {
            return .mediaLimit
        }
        if isExplicitContextLengthLimit(description) {
            return .contextLength
        }
        if status == 413 || isPayloadTooLarge(description) {
            return hasHistoricalMedia ? .mediaLimit : .contextLength
        }
        return nil
    }

    private static func isExplicitMediaLimit(_ description: String) -> Bool {
        let explicitCodes = [
            "too_many_images", "image_limit_exceeded", "max_images_exceeded",
            "too many images", "maximum number of images", "max images"
        ]
        if explicitCodes.contains(where: { description.contains($0) }) {
            return true
        }
        let mediaNouns = [
            "image", "photo", "media", "video", "attachment",
            "图片", "图像", "照片", "视频", "多媒体", "附件"
        ]
        let limitWords = [
            "limit", "exceed", "maximum", "max ", "too many", "at most",
            "up to", "more than", "too large", "上限", "超过", "超出", "过多", "最多", "限制", "过大"
        ]
        return mediaNouns.contains(where: { description.contains($0) })
            && limitWords.contains(where: { description.contains($0) })
    }

    private static func isExplicitContextLengthLimit(_ description: String) -> Bool {
        let indicators = [
            "context_length_exceeded", "max_tokens_exceeded", "prompt_too_long",
            "input_too_long", "token_limit", "too many tokens",
            "maximum context length", "context window", "prompt is too long",
            "exceeds the maximum", "exceeds maximum token", "input length",
            "range of input length", "上下文长度", "超过最大长度", "超出上下文",
            "token 上限", "token 限制", "超出最大 token", "tokens exceed"
        ]
        return indicators.contains(where: { description.contains($0) })
    }

    private static func isPayloadTooLarge(_ description: String) -> Bool {
        let indicators = [
            "provider_payload_too_large", "payload too large",
            "request entity too large", "body too large", "request too large",
            "请求体过大"
        ]
        return indicators.contains(where: { description.contains($0) })
    }
}
