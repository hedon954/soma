import Foundation

enum RecordMergePolicy {
    static func mergedMedia(
        _ existing: [MediaAttachmentReference],
        _ incoming: [MediaAttachmentReference]
    ) -> [MediaAttachmentReference] {
        var keys = Set(existing.map(mediaKey))
        var result = existing
        for attachment in incoming where keys.insert(mediaKey(attachment)).inserted {
            result.append(attachment)
        }
        return result
    }

    static func mergedText(_ existing: String, _ incoming: String) -> String {
        let old = existing.trimmingCharacters(in: .whitespacesAndNewlines)
        let new = incoming.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !new.isEmpty else { return old }
        guard !old.isEmpty else { return new }
        return old == new || old.contains(new) ? old : "\(old)\n\(new)"
    }

    private static func mediaKey(_ attachment: MediaAttachmentReference) -> String {
        "\(attachment.kind.rawValue)|\(attachment.path)"
    }
}
