import Foundation

/// Deterministic, glossary-constrained transcript correction.
///
/// ASR services available through the current online endpoint do not expose a
/// prompt or hotword field, so known names are repaired after recognition.
/// Two rules are supported:
/// - Mandarin homophones: a recognized span whose toneless pinyin equals a
///   glossary term is replaced by the term (e.g. 下总 → 夏总).
/// - Explicit aliases: non-homophone confusions declared by the user or
///   imported with a contact (e.g. `夏总=下属`).
///
/// The correction never touches numbers or spans outside the glossary.
public struct TranscriptionGlossary: Equatable, Sendable {
    private struct PinyinRule: Equatable, Sendable {
        let term: String
        let characters: [Character]
        let pinyin: String
    }

    private struct AliasRule: Equatable, Sendable {
        let alias: String
        let aliasLength: Int
        let term: String
    }

    private let pinyinRules: [PinyinRule]
    private let aliasRules: [AliasRule]
    /// Canonical terms entered by the user (or imported from contacts), in
    /// their original spelling. Used as ASR hotwords by providers that
    /// support decode-time biasing.
    public let terms: [String]

    public static let empty = TranscriptionGlossary(entries: [])

    public var isEmpty: Bool { pinyinRules.isEmpty && aliasRules.isEmpty }

    /// Splits a user-entered glossary into raw entries. Lines and
    /// semicolons separate entries; commas inside an entry separate aliases.
    public static func entries(from raw: String) -> [String] {
        raw.components(separatedBy: CharacterSet.newlines.union(CharacterSet(charactersIn: ";；")))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    /// Accepts entries of the form `term` or `term=alias1,alias2`.
    public init(entries: [String]) {
        var terms: [String] = []
        var aliases: [(alias: String, term: String)] = []
        for raw in entries {
            let entry = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !entry.isEmpty else { continue }
            let parts = entry.split(whereSeparator: { $0 == "=" || $0 == "＝" || $0 == ":" || $0 == "：" })
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            guard let term = parts.first else { continue }
            terms.append(term)
            for rest in parts.dropFirst() {
                for variant in rest.split(whereSeparator: { $0 == "," || $0 == "，" || $0 == "、" || $0 == "/" }) {
                    let alias = variant.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !alias.isEmpty, alias != term { aliases.append((alias, term)) }
                }
            }
        }

        var uniqueTerms: [String] = []
        var seen = Set<String>()
        for term in terms where seen.insert(term).inserted { uniqueTerms.append(term) }

        // Terms shorter than two characters are too ambiguous for pinyin
        // matching (a single homophone character appears in ordinary words).
        var rules: [PinyinRule] = []
        for term in uniqueTerms where term.count >= 2 {
            let characters = Array(term)
            let key = Self.tonelessPinyin(term)
            guard !key.isEmpty, key != term.lowercased() else { continue }
            rules.append(PinyinRule(term: term, characters: characters, pinyin: key))
        }
        // Drop homophone groups that map to more than one glossary term:
        // replacing one valid term with another would be arbitrary.
        let grouped = Dictionary(grouping: rules, by: \.pinyin)
        rules = grouped.values.filter { $0.count == 1 }.compactMap(\.first)
        rules.sort { $0.characters.count > $1.characters.count }

        let uniqueTermsSet = Set(uniqueTerms)
        var aliasRules: [AliasRule] = []
        var seenAliases = Set<String>()
        for (alias, term) in aliases.sorted(by: { $0.alias.count > $1.alias.count }) {
            let lowered = alias.lowercased()
            guard seenAliases.insert(lowered).inserted else { continue }
            // Never rewrite another glossary term through an alias.
            guard !uniqueTermsSet.contains(alias) else { continue }
            aliasRules.append(AliasRule(alias: alias, aliasLength: alias.count, term: term))
        }

        self.pinyinRules = rules
        self.aliasRules = aliasRules
        self.terms = uniqueTerms
    }

    /// Returns the text with glossary terms restored. Unlisted spans, numbers
    /// and punctuation are returned unchanged.
    public func correcting(_ text: String) -> String {
        guard !isEmpty, !text.isEmpty else { return text }
        let characters = Array(text)
        var result = ""
        result.reserveCapacity(text.count)
        var index = 0
        var pinyinCache: [String: String] = [:]
        while index < characters.count {
            if let replacement = aliasReplacement(in: characters, at: index) {
                result.append(replacement.term)
                index += replacement.length
                continue
            }
            if let replacement = pinyinReplacement(in: characters, at: index, cache: &pinyinCache) {
                result.append(replacement.term)
                index += replacement.length
                continue
            }
            result.append(characters[index])
            index += 1
        }
        return result
    }

    private func aliasReplacement(in characters: [Character], at index: Int) -> (term: String, length: Int)? {
        for rule in aliasRules where index + rule.aliasLength <= characters.count {
            let candidate = String(characters[index..<(index + rule.aliasLength)])
            guard candidate.lowercased() == rule.alias.lowercased() else { continue }
            if Self.containsHanzi(rule.alias) || Self.hasWordBoundaries(in: characters, index: index, alias: rule.alias) {
                return (rule.term, rule.aliasLength)
            }
        }
        return nil
    }

    private func pinyinReplacement(in characters: [Character], at index: Int, cache: inout [String: String]) -> (term: String, length: Int)? {
        for rule in pinyinRules where index + rule.characters.count <= characters.count {
            let span = characters[index..<(index + rule.characters.count)]
            guard !span.contains(where: { !Self.isHanzi($0) }) else { continue }
            let candidate = String(span)
            if candidate == rule.term { continue }
            let key: String
            if let cached = cache[candidate] {
                key = cached
            } else {
                key = Self.tonelessPinyin(candidate)
                cache[candidate] = key
            }
            if key == rule.pinyin { return (rule.term, rule.characters.count) }
        }
        return nil
    }

    private static func hasWordBoundaries(in characters: [Character], index: Int, alias: String) -> Bool {
        let end = index + alias.count
        let leftOK = index == 0 || !characters[index - 1].isLetter && !characters[index - 1].isNumber
        let rightOK = end >= characters.count || !characters[end].isLetter && !characters[end].isNumber
        return leftOK && rightOK
    }

    private static func containsHanzi(_ text: String) -> Bool {
        text.contains(where: isHanzi)
    }

    private static func isHanzi(_ character: Character) -> Bool {
        character.unicodeScalars.contains { scalar in
            (0x4E00...0x9FFF).contains(scalar.value) || (0x3400...0x4DBF).contains(scalar.value)
                || (0x20000...0x2A6DF).contains(scalar.value)
        }
    }

    private static func tonelessPinyin(_ text: String) -> String {
        let latin = text.applyingTransform(.mandarinToLatin, reverse: false) ?? text
        let folded = latin.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        return String(folded.filter { $0.isLetter || $0.isNumber }).lowercased()
    }
}
