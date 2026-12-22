import Foundation
import PDFKit

public enum KnowledgeStatus: String, Codable, Sendable { case processing, ready, failed, removed }
public enum KnowledgeEvidenceStatus: String, Sendable { case current, superseded, removed, missing }
public struct KnowledgeEvidence: Sendable {
    public let passage: KnowledgePassage?
    public let status: KnowledgeEvidenceStatus
}

public struct KnowledgeScope: Codable, Equatable, Sendable {
    public var documentIDs: Set<UUID>
    public var projectIDs: Set<UUID>
    public init(documentIDs: Set<UUID> = [], projectIDs: Set<UUID> = []) {
        self.documentIDs = documentIDs; self.projectIDs = projectIDs
    }
}

public struct KnowledgePassage: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let documentID: UUID
    public let version: Int
    public let title: String
    public let text: String
    public let paragraph: Int
    public var page: Int?
    public var retrievalParentID: UUID?
}

public struct KnowledgeDocument: Identifiable, Codable, Sendable {
    public let id: UUID
    public var title: String
    public var projectID: UUID?
    public var status: KnowledgeStatus
    public var version: Int
    public var passages: [KnowledgePassage]
    public var issue: String?
    public var sourceMeetingID: UUID?
}

public struct KnowledgeProject: Identifiable, Codable, Sendable {
    public let id: UUID
    public var name: String
}

public enum KnowledgeError: LocalizedError {
    case unsupportedFormat, unreadableText
    public var errorDescription: String? {
        switch self {
        case .unsupportedFormat: "请导入 Markdown、TXT 或可提取文本的 PDF。"
        case .unreadableText: "没有可提取的文本，请检查编码或转换为 UTF-8 文本。"
        }
    }
}

/// A local, explicitly scoped corpus. Document IDs never depend on filenames.
public actor KnowledgeLibrary {
    private let directory: URL
    private var documents: [KnowledgeDocument]
    private var projectList: [KnowledgeProject]
    private var passageIndex: [UUID: (document: Int, passage: Int)] = [:]
    private var snapshotVersion = 0
    private var evidenceVersion = 0

    public init(directory: URL) throws {
        self.directory = directory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let catalog = directory.appendingPathComponent("catalog.json")
        documents = FileManager.default.fileExists(atPath: catalog.path)
            ? try JSONDecoder().decode([KnowledgeDocument].self, from: Data(contentsOf: catalog)) : []
        let projects = directory.appendingPathComponent("projects.json")
        projectList = FileManager.default.fileExists(atPath: projects.path)
            ? try JSONDecoder().decode([KnowledgeProject].self, from: Data(contentsOf: projects)) : []
        var catalogChanged = false
        if documents.contains(where: { $0.status == .processing }) {
            for index in documents.indices where documents[index].status == .processing {
                documents[index].status = .failed
                documents[index].issue = "上次资料处理未完成，请重新选择原文件并重试。"
            }
            catalogChanged = true
        }
        for index in documents.indices where documents[index].status == .ready {
            let document = documents[index]
            let indexed = Set(document.passages.compactMap(\.retrievalParentID))
            for passage in document.passages where passage.version == document.version && passage.text.count > 1_000 && !indexed.contains(passage.id) {
                documents[index].passages += Self.evidenceChunks(passage.text).map {
                    KnowledgePassage(id: UUID(), documentID: passage.documentID, version: passage.version,
                        title: passage.title, text: $0, paragraph: passage.paragraph, page: passage.page, retrievalParentID: passage.id)
                }
                catalogChanged = true
            }
        }
        if catalogChanged {
            try JSONEncoder().encode(documents).write(to: catalog, options: .atomic)
        }
        passageIndex = Self.makePassageIndex(documents)
        snapshotVersion = 1
        evidenceVersion = 1
    }

    public func list() -> [KnowledgeDocument] { documents.filter { $0.status != .removed } }

    public func projects() -> [KnowledgeProject] { projectList }

    /// Increments on every catalog change that affects what the UI lists.
    public var currentSnapshotVersion: Int { snapshotVersion }

    /// Increments only when document passages or their validity can change.
    public var currentEvidenceVersion: Int { evidenceVersion }

    public func importConfirmedMinutes(meeting: MeetingRecord, assistant: AssistantState, projectID: UUID? = nil) throws -> KnowledgeDocument {
        let notes = assistant.notes.filter { note in
            note.isConfirmed && !note.needsReview && note.sourceTexts != nil && !note.utteranceIDs.isEmpty && note.utteranceIDs.allSatisfy {
                meeting.speechEvidence(for: $0, textAtGeneration: note.sourceTexts?[$0]).status == .current
            }
        }
        guard !notes.isEmpty else { throw WorkspaceError.invalidTransition }
        let id = UUID()
        let title = meeting.title + " · 已确认纪要"
        let paragraphs = notes.map { note -> String in
            var text = note.text
            if note.kind == .action {
                let owner = meeting.speechEvidence(for: note.ownerUtteranceID).utterance?.speaker.name ?? "待确认"
                text += "\n负责人：\(owner)；期限：\(note.due ?? "待确认")；\(note.isCompleted ? "已完成" : "未完成")"
            }
            if note.kind == .openQuestion { text = "未决问题：" + text }
            return text
        }
        let passages = paragraphs.enumerated().flatMap { index, text in
            Self.evidenceChunks(text).map {
                KnowledgePassage(id: UUID(), documentID: id, version: 1, title: title, text: $0, paragraph: index + 1)
            }
        }
        let document = KnowledgeDocument(id: id, title: title, projectID: projectID, status: .ready, version: 1, passages: passages, sourceMeetingID: meeting.id)
        try Data(paragraphs.joined(separator: "\n\n").utf8).write(to: directory.appendingPathComponent("\(id.uuidString)-v1.txt"), options: .atomic)
        let updated = documents + [document]
        try JSONEncoder().encode(updated).write(to: directory.appendingPathComponent("catalog.json"), options: .atomic)
        documents = updated
        passageIndex = Self.makePassageIndex(documents)
        snapshotVersion += 1
        evidenceVersion += 1
        return document
    }

    public func createProject(name: String) throws -> KnowledgeProject {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw WorkspaceError.invalidUtterance }
        let project = KnowledgeProject(id: UUID(), name: name)
        let updated = projectList + [project]
        try JSONEncoder().encode(updated).write(to: directory.appendingPathComponent("projects.json"), options: .atomic)
        projectList = updated
        snapshotVersion += 1
        return project
    }

    public func assignDocument(_ id: UUID, to projectID: UUID?) throws {
        guard let index = documents.firstIndex(where: { $0.id == id }),
              projectID == nil || projectList.contains(where: { $0.id == projectID }) else { throw WorkspaceError.invalidTransition }
        let old = documents[index].projectID
        documents[index].projectID = projectID
        do { try persist() } catch { documents[index].projectID = old; throw error }
        snapshotVersion += 1
    }

    public func retryImport(_ id: UUID, from url: URL) throws -> KnowledgeDocument {
        guard documents.contains(where: { $0.id == id && $0.status == .failed }) else { throw WorkspaceError.invalidTransition }
        return try importFile(url, replacing: id)
    }

    public func importFile(_ url: URL, projectID: UUID? = nil, replacing existingID: UUID? = nil) throws -> KnowledgeDocument {
        let existingIndex = existingID.flatMap { id in documents.firstIndex { $0.id == id && $0.status != .removed } }
        if existingID != nil && existingIndex == nil { throw WorkspaceError.invalidTransition }
        let previous = existingIndex.map { documents[$0] }
        let id = previous?.id ?? UUID()
        var document = KnowledgeDocument(id: id, title: url.deletingPathExtension().lastPathComponent,
                                         projectID: projectID ?? previous?.projectID, status: .processing, version: (previous?.version ?? 0) + 1, passages: previous?.passages ?? [])
        let index = existingIndex ?? documents.count
        if existingIndex != nil { documents[index] = document } else { documents.append(document) }
        do { try persist() }
        catch {
            if let previous { documents[index] = previous }
            else { documents.remove(at: index) }
            throw error
        }
        do {
            let pages: [(Int?, String)]
            if url.pathExtension.lowercased() == "pdf" {
                guard let pdf = PDFDocument(url: url), !pdf.isLocked else { throw KnowledgeError.unreadableText }
                pages = (0..<pdf.pageCount).compactMap { index in pdf.page(at: index)?.string.map { (index + 1, $0) } }
            } else {
                guard ["md", "markdown", "txt"].contains(url.pathExtension.lowercased()) else { throw KnowledgeError.unsupportedFormat }
                pages = [(nil, try String(contentsOf: url, encoding: .utf8))]
            }
            for (page, text) in pages {
                let paragraphs = text.components(separatedBy: "\n\n").filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                document.passages += paragraphs.enumerated().flatMap { index, text in
                    Self.evidenceChunks(text).map {
                        KnowledgePassage(id: UUID(), documentID: id, version: document.version, title: document.title, text: $0, paragraph: index + 1, page: page)
                    }
                }
            }
            guard document.passages.contains(where: { $0.version == document.version }) else { throw KnowledgeError.unreadableText }
            try FileManager.default.copyItem(at: url, to: directory.appendingPathComponent("\(id.uuidString)-v\(document.version)").appendingPathExtension(url.pathExtension.lowercased()))
            document.status = .ready
        } catch {
            document.status = .failed
            document.issue = error.localizedDescription
        }
        documents[index] = document
        try persist()
        passageIndex = Self.makePassageIndex(documents)
        snapshotVersion += 1
        evidenceVersion += 1
        return document
    }

    public func search(_ query: String, scope: KnowledgeScope, limit: Int = 8) throws -> [KnowledgePassage] {
        let terms = Self.terms(String(query.prefix(1_000)))
        guard !terms.isEmpty, limit > 0 else { return [] }
        let selected = documents.filter {
            $0.status == .ready && (scope.documentIDs.contains($0.id) || $0.projectID.map { scope.projectIDs.contains($0) } == true)
        }.flatMap { doc in
            let originals = Set(doc.passages.compactMap(\.retrievalParentID))
            return doc.passages.filter { $0.version == doc.version && !originals.contains($0.id) }
        }
        let ranked: [(KnowledgePassage, Int)] = selected.map { passage in
            let haystack = (passage.title + " " + passage.text).lowercased()
            let score = terms.filter { term in haystack.contains(term) }.count
            return (passage, score)
        }
        return ranked.filter { $0.1 > 0 }.sorted {
            $0.1 == $1.1 ? $0.0.paragraph < $1.0.paragraph : $0.1 > $1.1
        }.prefix(min(limit, 32)).map(\.0)
    }

    public func remove(_ id: UUID) throws {
        guard let index = documents.firstIndex(where: { $0.id == id }) else { throw WorkspaceError.invalidTransition }
        let previous = documents[index].status
        documents[index].status = .removed
        do { try persist() }
        catch { documents[index].status = previous; throw error }
        snapshotVersion += 1
        evidenceVersion += 1
    }

    public func resolve(_ passageID: UUID) -> KnowledgeEvidence {
        guard let entry = passageIndex[passageID],
              documents.indices.contains(entry.document) else {
            return KnowledgeEvidence(passage: nil, status: .missing)
        }
        let document = documents[entry.document]
        guard document.passages.indices.contains(entry.passage) else {
            return KnowledgeEvidence(passage: nil, status: .missing)
        }
        let passage = document.passages[entry.passage]
        let status: KnowledgeEvidenceStatus = document.status == .removed ? .removed
            : (document.version == passage.version ? .current : .superseded)
        return KnowledgeEvidence(passage: passage, status: status)
    }

    public func areCurrent(_ passageIDs: [UUID]) -> Bool {
        passageIDs.allSatisfy { resolve($0).status == .current }
    }

    private static func makePassageIndex(_ documents: [KnowledgeDocument]) -> [UUID: (document: Int, passage: Int)] {
        var index: [UUID: (document: Int, passage: Int)] = [:]
        index.reserveCapacity(documents.reduce(0) { $0 + $1.passages.count })
        for (documentIndex, document) in documents.enumerated() {
            for (passageIndex, passage) in document.passages.enumerated() {
                index[passage.id] = (documentIndex, passageIndex)
            }
        }
        return index
    }

    private func persist() throws {
        try JSONEncoder().encode(documents).write(to: directory.appendingPathComponent("catalog.json"), options: .atomic)
    }

    private static func evidenceChunks(_ text: String) -> [String] {
        let characters = Array(text)
        guard characters.count > 1_000 else { return [text] }
        var chunks: [String] = []
        var start = 0
        while start < characters.count {
            let end = min(start + 1_000, characters.count)
            chunks.append(String(characters[start..<end]))
            if end == characters.count { break }
            start = end - 120
        }
        return chunks
    }

    private static func terms(_ text: String) -> Set<String> {
        let words = text.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
        return Set(words.flatMap { word -> [String] in
            let chars = Array(word)
            if chars.contains(where: { $0.unicodeScalars.contains { $0.value > 0x2E80 } }), chars.count > 1 {
                return (0..<(chars.count - 1)).map { String(chars[$0...($0 + 1)]) }
            }
            return [word]
        })
    }
}
