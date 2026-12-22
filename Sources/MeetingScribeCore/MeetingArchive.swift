import Foundation
import AVFoundation

public enum ArchiveError: Error, Equatable, LocalizedError {
    case audioUnavailable
    case invalidAudio
    case invalidRecognition

    public var errorDescription: String? {
        switch self {
        case .audioUnavailable: "这段语音尚未保存或已被清理"
        case .invalidAudio: "语音时间范围或音频格式无效"
        case .invalidRecognition: "转录结果的时间范围无效，原音和未完成标记已保留"
        }
    }
}

public struct ArchiveListing: Sendable {
    public let records: [MeetingRecord]
    public let unreadableCount: Int
}
public struct ArchivedMeeting: Sendable {
    public let record: MeetingRecord
    public let assistant: AssistantState
}

public enum AudioRetentionPolicy: Codable, Equatable, Sendable { case keepForever, days(Int) }

/// Persistent local records, accessed through the same API after app restarts.
public actor MeetingArchive {
    private let directory: URL
    private var recordCache: [UUID: (modified: Date?, record: MeetingRecord)] = [:]
    private var assistantCache: [UUID: (modified: Date, state: AssistantState)] = [:]

    public init(directory: URL) throws {
        self.directory = directory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("audio"), withIntermediateDirectories: true)
    }

    public func save(_ record: MeetingRecord) throws {
        let url = recordURL(record.id)
        if FileManager.default.fileExists(atPath: url.path) {
            guard (try load(record.id).revision ?? 0) <= (record.revision ?? 0) else { return }
        }
        let data = try JSONEncoder().encode(record)
        try data.write(to: url, options: .atomic)
        if let modified = modificationDate(url) { recordCache[record.id] = (modified, record) }
    }

    public func load(_ id: UUID) throws -> MeetingRecord {
        let url = recordURL(id)
        let modified = modificationDate(url)
        if modified == nil, !FileManager.default.fileExists(atPath: url.path) {
            recordCache[id] = nil
            throw CocoaError(.fileReadNoSuchFile)
        }
        if let modified, let cached = recordCache[id], cached.modified == modified {
            return cached.record
        }
        let record = try JSONDecoder().decode(MeetingRecord.self, from: Data(contentsOf: url))
        if let modified { recordCache[id] = (modified, record) }
        return record
    }

    public func open(_ id: UUID) throws -> ArchivedMeeting {
        ArchivedMeeting(record: try load(id), assistant: try loadAssistant(for: id))
    }

    public func saveAssistant(_ state: AssistantState, for id: UUID) throws {
        _ = try load(id)
        guard try loadAssistant(for: id).revision <= state.revision else { return }
        let folder = directory.appendingPathComponent("assistant")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = assistantURL(id)
        try JSONEncoder().encode(state).write(to: url, options: .atomic)
        if let modified = modificationDate(url) { assistantCache[id] = (modified, state) }
    }

    public func loadAssistant(for id: UUID) throws -> AssistantState {
        let url = assistantURL(id)
        guard let modified = modificationDate(url) else {
            assistantCache[id] = nil
            return AssistantState()
        }
        if let cached = assistantCache[id], cached.modified == modified { return cached.state }
        let state = try JSONDecoder().decode(AssistantState.self, from: Data(contentsOf: url))
        assistantCache[id] = (modified, state)
        return state
    }

    public func list(query: String = "", since: Date? = nil, until: Date? = nil) throws -> ArchiveListing {
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        let ids = files.filter { $0.pathExtension == "json" }.compactMap { UUID(uuidString: $0.deletingPathExtension().lastPathComponent) }
        var readable: [MeetingRecord] = []
        var unreadable = 0
        for id in ids {
            do { readable.append(try load(id)) }
            catch { unreadable += 1 }
        }
        let records = readable.filter { record in
            if let since, (record.startedAt ?? .distantPast) < since { return false }
            if let until, (record.startedAt ?? .distantFuture) > until { return false }
            if query.isEmpty || record.title.localizedCaseInsensitiveContains(query) { return true }
            if record.utterances.contains(where: { $0.text.localizedCaseInsensitiveContains(query) || $0.speaker.name.localizedCaseInsensitiveContains(query) }) { return true }
            guard let assistant = try? loadAssistant(for: record.id) else { return false }
            if assistant.notes.contains(where: { $0.text.localizedCaseInsensitiveContains(query) }) { return true }
            if assistant.assistance.contains(where: {
                $0.question.localizedCaseInsensitiveContains(query) || $0.text.localizedCaseInsensitiveContains(query)
            }) { return true }
            return assistant.conversation.contains(where: {
                $0.question.localizedCaseInsensitiveContains(query) || $0.text.localizedCaseInsensitiveContains(query)
            })
        }.sorted { ($0.startedAt ?? .distantPast) > ($1.startedAt ?? .distantPast) }
        return ArchiveListing(records: records, unreadableCount: unreadable)
    }

    public func recover(_ id: UUID) throws -> MeetingRecord {
        var record = try load(id)
        guard [.recording, .loading, .finishing].contains(record.phase) else { return record }
        var audioDuration: TimeInterval = 0
        for source in [AudioSource.microphone, .system] {
            let attributes = try? FileManager.default.attributesOfItem(atPath: audioURL(id, source: source).path)
            let end = ((attributes?[.size] as? NSNumber)?.doubleValue ?? 0) / 64_000
            audioDuration = max(audioDuration, end)
            // A streaming connection can deliver final sentences out of order.
            // Its latest saved sentence does not prove earlier audio was processed.
            let streaming = record.recordingSettings?.transcriptionProvider == "tencent"
            let start = streaming ? 0 : (record.utterances.filter { $0.source == source }.map(\.end).max() ?? 0)
            if end > start + 0.05,
               !(record.processingIssues ?? []).contains(where: { $0.kind == .transcription && $0.source == source && $0.start <= start && $0.end >= end }) {
                if record.processingIssues == nil { record.processingIssues = [] }
                record.processingIssues?.append(MeetingProcessingIssue(id: UUID(), kind: .transcription, source: source,
                    start: start, end: end, message: streaming
                        ? "上次退出时此区间的转录完整性尚未确认，原音已保存，可回听核对并补转录。"
                        : "上次退出时此区间尚未完成转录，原音已保存，可回听核对。"))
            }
        }
        let duration = max(audioDuration, record.utterances.map(\.end).max() ?? 0)
        record.endedAt = record.startedAt?.addingTimeInterval(duration)
        record.phase = .review
        record.failureMessage = "上次录制未正常结束，已恢复保存的内容；未保存的部分无法还原。"
        record.advanceRevision()
        try save(record)
        return record
    }

    /// Retries a saved gap only after capture has stopped. No changes are
    /// persisted until every audio window has been recognized successfully.
    public func retryTranscription(issueID: UUID, in id: UUID, recognizer: any SpeechRecognizing) async throws -> MeetingRecord {
        let initial = try load(id)
        guard [.review, .archived].contains(initial.phase), initial.audioRemovedAt == nil,
              let issue = initial.processingIssues?.first(where: { $0.id == issueID && $0.kind == .transcription }),
              issue.start.isFinite, issue.end.isFinite, issue.start >= 0, issue.end > issue.start,
              issue.end < Double(Int64.max / 64_000) else {
            throw WorkspaceError.invalidTransition
        }
        try await recognizer.prepare()
        var recovered: [Utterance] = []
        let firstFrame = Int((issue.start * 16_000).rounded())
        let finalFrame = Int((issue.end * 16_000).rounded())
        guard finalFrame > firstFrame else { throw ArchiveError.invalidAudio }
        let covered = initial.utterances.compactMap { utterance -> Range<Int>? in
            guard utterance.source == issue.source, utterance.start.isFinite, utterance.end.isFinite,
                  utterance.end > issue.start, utterance.start < issue.end else { return nil }
            let start = Int((max(issue.start, utterance.start) * 16_000).rounded())
            let end = Int((min(issue.end, utterance.end) * 16_000).rounded())
            return end > start ? start..<end : nil
        }.sorted { $0.lowerBound < $1.lowerBound }
        var cursor = firstFrame
        var uncovered: [Range<Int>] = []
        for range in covered {
            if range.lowerBound > cursor { uncovered.append(cursor..<range.lowerBound) }
            cursor = max(cursor, range.upperBound)
        }
        if cursor < finalFrame { uncovered.append(cursor..<finalFrame) }
        for range in uncovered {
            var segmenter = SilenceEndpointSegmenter()
            var windows: [Range<Int>] = []
            var cursor = range.lowerBound
            let chunkFrames = 240_000
            while cursor < range.upperBound {
                try Task.checkCancellation()
                let chunkEnd = min(range.upperBound, cursor + chunkFrames)
                let clip = Utterance(text: "", start: Double(cursor) / 16_000, end: Double(chunkEnd) / 16_000, source: issue.source, speaker: .unknown)
                windows.append(contentsOf: segmenter.append(try audioSamples(for: clip, in: id), atFrame: cursor))
                cursor = chunkEnd
            }
            if let tail = segmenter.finish() { windows.append(tail) }
            for window in windows {
                try Task.checkCancellation()
                let start = Double(window.lowerBound) / 16_000
                let end = Double(window.upperBound) / 16_000
                let clip = Utterance(text: "", start: start, end: end, source: issue.source, speaker: .unknown)
                let samples = try audioSamples(for: clip, in: id)
                let results = try await recognizer.recognize(samples)
                for result in results {
                    let text = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard result.start.isFinite, result.end.isFinite, result.start >= 0,
                          result.end > result.start, result.end <= end - start + 0.05 else {
                        throw ArchiveError.invalidRecognition
                    }
                    guard !text.isEmpty else { continue }
                    let begin = start + max(0, result.start)
                    let finish = min(end, start + result.end)
                    guard finish > begin else { continue }
                    let speaker: SpeakerIdentity = initial.mode == .online ? (issue.source == .microphone ? .you : .remote) : .unknown
                    recovered.append(Utterance(text: text, start: begin, end: finish, source: issue.source, speaker: speaker))
                }
            }
        }
        try Task.checkCancellation()
        var current = try load(id)
        guard current.revision == initial.revision, current.audioRemovedAt == nil,
              current.processingIssues?.contains(where: { $0.id == issueID }) == true else { throw WorkspaceError.invalidTransition }
        current.utterances.append(contentsOf: recovered)
        current.utterances.sort { $0.start < $1.start }
        current.processingIssues?.removeAll { $0.id == issueID }
        current.advanceRevision()
        try save(current)
        return current
    }

    public func finalize(_ id: UUID, projectID: UUID? = nil) throws -> MeetingRecord {
        var record = try load(id)
        guard record.phase == .review || record.phase == .archived else { throw WorkspaceError.invalidTransition }
        record.phase = .archived
        record.projectID = projectID
        record.advanceRevision()
        try save(record)
        return record
    }

    public func retentionPolicy() throws -> AudioRetentionPolicy {
        let url = directory.appendingPathComponent("retention.json")
        guard FileManager.default.fileExists(atPath: url.path) else { return .keepForever }
        return try JSONDecoder().decode(AudioRetentionPolicy.self, from: Data(contentsOf: url))
    }

    public func setRetentionPolicy(_ policy: AudioRetentionPolicy) throws {
        if case .days(let days) = policy, days < 1 || days > 3_650 { throw WorkspaceError.invalidTransition }
        try JSONEncoder().encode(policy).write(to: directory.appendingPathComponent("retention.json"), options: .atomic)
    }

    public func cleanExpiredAudio(at date: Date) throws -> [UUID] {
        guard case .days(let days) = try retentionPolicy(), days > 0, days <= 3_650 else { return [] }
        let cutoff = date.addingTimeInterval(-Double(days) * 86_400)
        let expired = try list().records.filter { $0.phase == .archived && $0.audioRemovedAt == nil && $0.endedAt.map { $0 < cutoff } == true }
        for record in expired { try removeAudio(record.id, at: date) }
        return expired.map(\.id)
    }

    public func removeAudio(_ id: UUID, at date: Date) throws {
        var record = try load(id)
        guard [.review, .archived, .failed, .cancelled].contains(record.phase) else { throw WorkspaceError.invalidTransition }
        for source in [AudioSource.microphone, .system] {
            let url = audioURL(id, source: source)
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
        }
        let previews = directory.appendingPathComponent("previews").appendingPathComponent(id.uuidString)
        if FileManager.default.fileExists(atPath: previews.path) { try FileManager.default.removeItem(at: previews) }
        record.audioRemovedAt = date
        record.advanceRevision()
        try save(record)
    }

    public func moveToTrash(_ id: UUID) throws {
        let record = try load(id)
        guard [.review, .archived, .failed, .cancelled, .preparing].contains(record.phase) else { throw WorkspaceError.invalidTransition }
        let folder = directory.appendingPathComponent("trash").appendingPathComponent(id.uuidString)
        guard !FileManager.default.fileExists(atPath: folder.path) else { throw WorkspaceError.invalidTransition }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        do { try moveAssets(trashAssets(id, folder: folder)) }
        catch {
            if (try? FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty) == true { try? FileManager.default.removeItem(at: folder) }
            throw error
        }
        recordCache[id] = nil
        assistantCache[id] = nil
    }

    public func restoreFromTrash(_ id: UUID) throws {
        let folder = directory.appendingPathComponent("trash").appendingPathComponent(id.uuidString)
        guard FileManager.default.fileExists(atPath: folder.appendingPathComponent("record.json").path),
              !FileManager.default.fileExists(atPath: recordURL(id).path) else { throw WorkspaceError.invalidTransition }
        try moveAssets(trashAssets(id, folder: folder).map { ($0.1, $0.0) })
        try FileManager.default.removeItem(at: folder)
        recordCache[id] = nil
        assistantCache[id] = nil
    }

    /// Permanently removes one already-trashed meeting and all of its archived assets.
    /// The operation is intentionally scoped to the trash folder so an active or
    /// restored meeting cannot be selected by mistake.
    public func permanentlyDeleteFromTrash(_ id: UUID) throws {
        let folder = directory.appendingPathComponent("trash").appendingPathComponent(id.uuidString)
        guard FileManager.default.fileExists(atPath: folder.appendingPathComponent("record.json").path),
              !FileManager.default.fileExists(atPath: recordURL(id).path) else {
            throw WorkspaceError.invalidTransition
        }
        try FileManager.default.removeItem(at: folder)
        recordCache[id] = nil
        assistantCache[id] = nil
    }

    public func trashedMeetings() throws -> [MeetingRecord] {
        try listTrash().records
    }

    /// Lists recoverable meetings without allowing one incomplete or corrupt
    /// trash entry to hide the rest of the recovery surface.
    public func listTrash() throws -> ArchiveListing {
        let root = directory.appendingPathComponent("trash")
        guard FileManager.default.fileExists(atPath: root.path) else {
            return ArchiveListing(records: [], unreadableCount: 0)
        }
        let folders = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        var readable: [MeetingRecord] = []
        var unreadable = 0
        for folder in folders {
            let recordURL = folder.appendingPathComponent("record.json")
            guard FileManager.default.fileExists(atPath: recordURL.path) else {
                unreadable += 1
                continue
            }
            do {
                readable.append(try JSONDecoder().decode(MeetingRecord.self, from: Data(contentsOf: recordURL)))
            } catch {
                unreadable += 1
            }
        }
        return ArchiveListing(
            records: readable.sorted { ($0.startedAt ?? .distantPast) > ($1.startedAt ?? .distantPast) },
            unreadableCount: unreadable
        )
    }

    private func trashAssets(_ id: UUID, folder: URL) -> [(URL, URL)] {
        [AudioSource.microphone, .system].map { (audioURL(id, source: $0), folder.appendingPathComponent("\($0.rawValue).pcm")) } + [
            (directory.appendingPathComponent("assistant/\(id.uuidString).json"), folder.appendingPathComponent("assistant.json")),
            (directory.appendingPathComponent("previews/\(id.uuidString)"), folder.appendingPathComponent("previews")),
            (recordURL(id), folder.appendingPathComponent("record.json"))
        ]
    }

    private func moveAssets(_ pairs: [(URL, URL)]) throws {
        var moved: [(URL, URL)] = []
        do {
            for (source, destination) in pairs where FileManager.default.fileExists(atPath: source.path) {
                try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                try FileManager.default.moveItem(at: source, to: destination)
                moved.append((source, destination))
            }
        } catch {
            for (source, destination) in moved.reversed() { try? FileManager.default.moveItem(at: destination, to: source) }
            throw error
        }
    }

    /// Audio is stored as 16 kHz mono little-endian float PCM, one track per source.
    public func appendAudio(_ samples: [Float], source: AudioSource, at time: TimeInterval, to id: UUID) throws {
        guard time.isFinite, time >= 0, time < Double(Int64.max / 64_000),
              samples.allSatisfy(\.isFinite) else { throw ArchiveError.invalidAudio }
        let url = audioURL(id, source: source)
        if !FileManager.default.fileExists(atPath: url.path) { try Data().write(to: url) }
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seek(toOffset: UInt64((time * 16_000).rounded()) * 4)
        let data = samples.map { $0.bitPattern.littleEndian }.withUnsafeBytes { Data($0) }
        try handle.write(contentsOf: data)
    }

    public func audioSamples(for utterance: Utterance, in id: UUID) throws -> [Float] {
        guard utterance.start.isFinite, utterance.end.isFinite,
              utterance.start >= 0, utterance.end > utterance.start,
              utterance.end < Double(Int64.max / 64_000) else { throw ArchiveError.invalidAudio }
        let url = audioURL(id, source: utterance.source)
        guard FileManager.default.fileExists(atPath: url.path) else { throw ArchiveError.audioUnavailable }
        let start = Int((utterance.start * 16_000).rounded())
        let count = Int((utterance.end * 16_000).rounded()) - start
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let size = try handle.seekToEnd()
        guard UInt64((start + count) * 4) <= size else { throw ArchiveError.audioUnavailable }
        try handle.seek(toOffset: UInt64(start * 4))
        guard let data = try handle.read(upToCount: count * 4), data.count == count * 4 else {
            throw ArchiveError.audioUnavailable
        }
        return data.withUnsafeBytes { bytes in
            (0..<count).map { index in
                Float(bitPattern: UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: index * 4, as: UInt32.self)))
            }
        }
    }

    public func playableClip(for utterance: Utterance, in id: UUID) throws -> URL {
        let samples = try audioSamples(for: utterance, in: id)
        let previews = directory.appendingPathComponent("previews").appendingPathComponent(id.uuidString)
        try FileManager.default.createDirectory(at: previews, withIntermediateDirectories: true)
        let firstFrame = Int((utterance.start * 16_000).rounded())
        let lastFrame = Int((utterance.end * 16_000).rounded())
        let name = "\(utterance.id.uuidString)-\(utterance.source.rawValue)-\(firstFrame)-\(lastFrame)"
        let url = previews.appendingPathComponent(name).appendingPathExtension("caf")
        guard let format = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let channel = buffer.floatChannelData?[0] else { throw ArchiveError.invalidAudio }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { source in
            if let base = source.baseAddress { channel.update(from: base, count: samples.count) }
        }
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        try file.write(from: buffer)
        return url
    }

    public func waveform(for utterance: Utterance, in id: UUID, bars: Int = 32) throws -> [Float] {
        guard (1...256).contains(bars) else { throw ArchiveError.invalidAudio }
        let samples = try audioSamples(for: utterance, in: id)
        return (0..<bars).map { index in
            let start = index * samples.count / bars
            let end = (index + 1) * samples.count / bars
            return samples[start..<end].map(abs).max() ?? 0
        }
    }

    private func audioURL(_ id: UUID, source: AudioSource) -> URL {
        directory.appendingPathComponent("audio").appendingPathComponent("\(id.uuidString)-\(source.rawValue).pcm")
    }

    private func recordURL(_ id: UUID) -> URL {
        directory.appendingPathComponent(id.uuidString).appendingPathExtension("json")
    }

    private func assistantURL(_ id: UUID) -> URL {
        directory.appendingPathComponent("assistant").appendingPathComponent(id.uuidString).appendingPathExtension("json")
    }

    private func modificationDate(_ url: URL) -> Date? {
        try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }
}
