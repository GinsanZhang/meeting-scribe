import Foundation

/// A bounded piece of source text shown beside an assistant interpretation.
/// When a verbatim supporting clause can be found, the UI can style `match`;
/// otherwise the complete source is returned so interpretation is never
/// presented as if it were a quote.
public struct EvidenceExcerpt: Equatable, Sendable {
    public let prefix: String
    public let match: String
    public let suffix: String
    public let isExactMatch: Bool

    public var fullText: String { prefix + match + suffix }

    public init(prefix: String, match: String, suffix: String, isExactMatch: Bool) {
        self.prefix = prefix
        self.match = match
        self.suffix = suffix
        self.isExactMatch = isExactMatch
    }

    public static func make(source: String, focus: String?, contextCharacters: Int = 96) -> Self {
        guard !source.isEmpty else { return Self(prefix: "", match: "", suffix: "", isExactMatch: false) }
        let candidates = candidatePhrases(from: focus)
        for candidate in candidates {
            guard let range = source.range(of: candidate, options: [.caseInsensitive, .diacriticInsensitive]) else { continue }
            let lowerOffset = source.distance(from: source.startIndex, to: range.lowerBound)
            let upperOffset = source.distance(from: source.startIndex, to: range.upperBound)
            let prefixStart = source.index(source.startIndex, offsetBy: max(0, lowerOffset - max(0, contextCharacters)))
            let suffixEnd = source.index(source.startIndex, offsetBy: min(source.count, upperOffset + max(0, contextCharacters)))
            return Self(
                prefix: String(source[prefixStart..<range.lowerBound]),
                match: String(source[range]),
                suffix: String(source[range.upperBound..<suffixEnd]),
                isExactMatch: true
            )
        }
        return Self(prefix: "", match: source, suffix: "", isExactMatch: false)
    }

    private static func candidatePhrases(from focus: String?) -> [String] {
        guard let focus else { return [] }
        let trimmed = focus.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let parts = trimmed.split(whereSeparator: { "，。！？；;,.!?\n".contains($0) })
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.count >= 4 }
        return ([trimmed] + parts).sorted { $0.count > $1.count }
    }
}
