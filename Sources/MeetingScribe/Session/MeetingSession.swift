import Foundation
import AVFoundation
import MeetingScribeCore

struct SpeechClipKey: Hashable {
    let utteranceID: UUID
    let meetingID: UUID
    let source: MeetingScribeCore.AudioSource
    let start: TimeInterval
    let end: TimeInterval
    init(_ utterance: Utterance, in meetingID: UUID) {
        utteranceID = utterance.id; self.meetingID = meetingID
        source = utterance.source; start = utterance.start; end = utterance.end
    }
}

/// Binds the tested recording service and native audio output to SwiftUI.
@MainActor
final class MeetingSession: ObservableObject {
    @Published private(set) var record: MeetingRecord?
    @Published private(set) var segments: [TranscriptSegment] = []
    @Published private(set) var streamingDrafts: [StreamingTranscriptDraft] = []
    @Published private(set) var summary = ""
    @Published private(set) var isSummarizing = false
    @Published private(set) var status = "就绪"
    @Published private(set) var preparationStage: RecordingPreparationStage = .idle
    @Published private(set) var issue: String?
    @Published private(set) var retryingTranscriptionIDs: Set<UUID> = []
    @Published private(set) var isStarting = false
    @Published private(set) var recordingSaveState: RecordingSaveState = .unsaved
    @Published private(set) var isRetryingSave = false
    @Published private(set) var isPreparingToQuit = false
    @Published private(set) var unsubmittedEditorIDs: Set<UUID> = []
    private(set) var terminationIssue: String?
    @Published private(set) var unsavedAssistantIDs: Set<UUID> = []
    @Published private(set) var failedAssistantIDs: Set<UUID> = []
    let audioLevels = AudioLevelState()
    @Published private(set) var isTestingAudio = false
    @Published private(set) var availableInputs: [AudioInputDevice] = []
    @Published private(set) var defaultInputName = "系统默认麦克风"
    @Published var microphoneUID = UserDefaults.standard.string(forKey: SettingsKey.microphoneUID) ?? ""
    @Published private(set) var waveforms: [SpeechClipKey: [Float]] = [:]
    @Published private(set) var unavailableAudio: Set<SpeechClipKey> = []
    @Published private(set) var playingClip: SpeechClipKey?
    @Published private(set) var removedAudioMeetings: Set<UUID> = []
    var playingSegmentID: UUID? { playingClip?.utteranceID }
    var playingMeetingID: UUID? { playingClip?.meetingID }
    @Published private(set) var history: [MeetingRecord] = []
    @Published private(set) var openedRecord: MeetingRecord?
    @Published private(set) var assistantState = AssistantState()
    @Published private(set) var openedAssistantState = AssistantState()
    @Published private(set) var knowledgeDocuments: [KnowledgeDocument] = []
    @Published private(set) var knowledgeProjects: [KnowledgeProject] = []
    @Published var selectedProjectID: UUID?
    @Published var selectedKnowledgeProjectIDs: Set<UUID> = []
    @Published private(set) var importingNames: [String] = []
    @Published var selectedDocumentIDs: Set<UUID> = []
    @Published var autonomousMinutesEnabled = true
    @Published var automaticQuestionsEnabled = true
    @Published var remindersEnabled = true
    @Published var lessDistraction = false
    @Published private(set) var isAsking = false
    @Published private(set) var pendingQuestion = ""
    @Published private(set) var speakerContacts: [SpeakerContact] = []
    @Published private(set) var rememberedVoices: [RememberedVoice] = []
    @Published private(set) var remoteVoices: [RemoteVoiceReference] = []
    @Published private(set) var lastSpeakerUndo: (id: UUID, meetingID: UUID)?
    @Published var questionUtteranceID: UUID?
    @Published private(set) var trashedRecords: [MeetingRecord] = []
    @Published private(set) var retention: AudioRetentionPolicy = .keepForever
    @Published var historySince: Date?
    @Published var historyUntil: Date?
    @Published var historyQuery = ""
    @Published var title = "新会议"
    @Published var meetingBackground = ""
    @Published var meetingGoals = ""
    @Published var mode: MeetingMode = .online
    @Published var systemAudioEnabled = (UserDefaults.standard.object(forKey: SettingsKey.captureSystemAudio) as? Bool) ?? true

    private let archive: MeetingArchive?
    private let knowledgeLibrary: KnowledgeLibrary?
    private let speakerDirectory: SpeakerDirectory?
    private let assistantModel: any AssistantGenerating
    private var assistants: [UUID: MeetingAssistant] = [:]
    private var savedAssistantRevisions: [UUID: Int] = [:]
    private var assistantTasks: [UUID: Task<Void, Never>] = [:]
    private var assistantObservations: [UUID: Task<Void, Never>] = [:]
    private var assistanceRetryTasks: [UUID: Task<Void, Never>] = [:]
    private var pendingAssistance: [UUID: MeetingRecord] = [:]
    private var pendingFullRefresh = Set<UUID>()
    private var submittedSpeech: [UUID: [Utterance]] = [:]
    private var meetingScopes: [UUID: KnowledgeScope] = [:]
    private var meetingPreferences: [UUID: AssistantPreferences] = [:]
    private var questionTask: Task<Void, Never>?
    private var questionRequest = UUID()
    private var recording: RecordingSession?
    private var activeCapture: NativeAudioCapture?
    private var startTask: Task<Void, Never>?
    private var preparationStageTask: Task<Void, Never>?
    private var observation: Task<Void, Never>?
    private var meterObservation: Task<Void, Never>?
    private var draftObservation: Task<Void, Never>?
    private var audioTest: Task<Void, Never>?
    private var audioTestTimeout: Task<Void, Never>?
    private var testCapture: NativeAudioCapture?
    private var summaryTask: Task<Void, Never>?
    private var player: AVAudioPlayer?
    private var playbackObserver: NativePlaybackObserver?
    @Published private(set) var playbackCaption = ""
    private var playbackRequest = UUID()
    private var openingRequest = UUID()
    private var pendingUserWrites = 0
    private var knowledgeSnapshotVersion: Int?

    var isPreparing: Bool { isStarting || record?.phase == .loading }
    var isRecording: Bool { record?.phase == .recording || record?.phase == .finishing }
    var isFinishing: Bool { record?.phase == .finishing }
    var playbackTime: TimeInterval { player?.currentTime ?? 0 }
    var playbackDuration: TimeInterval { player?.duration ?? 0 }
    var isPlaying: Bool { player?.isPlaying ?? false }
    var currentPlaybackCaption: String {
        guard let key = playingClip else { return "" }
        let sourceRecord = record?.id == key.meetingID ? record : openedRecord?.id == key.meetingID ? openedRecord : history.first { $0.id == key.meetingID }
        let matches: (Utterance) -> Bool = {
            $0.id == key.utteranceID && $0.source == key.source && $0.start == key.start && $0.end == key.end
        }
        let speech = sourceRecord?.utterances.first(where: matches) ?? sourceRecord?.utteranceHistory?.last(where: matches)
        return speech.map { "回听 · \($0.speaker.name) · \(formatTime($0.start))" } ?? playbackCaption
    }
    var hasUnsavedChanges: Bool { (record?.startedAt != nil && recordingSaveState != .saved) || !unsavedAssistantIDs.isEmpty || !unsubmittedEditorIDs.isEmpty }
    var hasSaveFailure: Bool {
        if case .failed = recordingSaveState { return true }
        return !failedAssistantIDs.isEmpty
    }
    var canStart: Bool { archive != nil && !isPreparing && !isRecording && !isTestingAudio && !hasUnsavedChanges && !isPreparingToQuit }

    var preparationStageTitle: String {
        switch preparationStage {
        case .idle: "等待开始"
        case .transcriptionModel:
            "准备在线转录"
        case .speakerModel: "准备说话人识别"
        case .audioSources: "检查录音权限与音源"
        case .ready: "音源已就绪"
        case .failed: "准备失败"
        case .cancelled: "已取消准备"
        }
    }

    var preparationStageDetail: String {
        guard preparationStage == .transcriptionModel else { return preparationStageTitle }
        return "正在检查在线转录配置。"
    }

    private var currentTranscriptionProvider: TranscriptionProvider {
        TranscriptionProvider.active(for: UserDefaults.standard.string(forKey: SettingsKey.transcriptionProvider))
    }

    init(storageDirectory: URL? = nil, assistantModel: any AssistantGenerating = SettingsAssistantModel()) {
        self.assistantModel = assistantModel
        do {
            let override = (Bundle.main.object(forInfoDictionaryKey: "MeetingScribeStorageRoot") as? String).map { URL(fileURLWithPath: $0) }
            let directory = try storageDirectory ?? override ?? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true).appendingPathComponent("com.meeting-scribe.app/Meetings")
            let records = try MeetingArchive(directory: directory)
            let library = try? KnowledgeLibrary(directory: directory.deletingLastPathComponent().appendingPathComponent("Knowledge"))
            archive = records
            knowledgeLibrary = library
            speakerDirectory = try? SpeakerDirectory(directory: directory.deletingLastPathComponent().appendingPathComponent("Speakers"))
            if library == nil { issue = "知识库暂时无法打开，仍可记录会议。请检查本地资料目录。" }
        } catch {
            archive = nil
            knowledgeLibrary = nil
            speakerDirectory = nil
            issue = "无法创建本地记录目录：\(error.localizedDescription)"
        }
    }

    deinit {
        observation?.cancel()
        meterObservation?.cancel()
        draftObservation?.cancel()
        audioTest?.cancel()
        audioTestTimeout?.cancel()
        startTask?.cancel()
        summaryTask?.cancel()
        questionTask?.cancel()
        for task in assistantTasks.values { task.cancel() }
        for task in assistantObservations.values { task.cancel() }
        for task in assistanceRetryTasks.values { task.cancel() }
        let active = recording
        let test = testCapture
        Task { _ = await active?.stop(); await test?.stop() }
    }

    var transcriptText: String {
        segments.map { "[\(formatTime($0.start))] \($0.speaker.displayName)：\($0.text)" }.joined(separator: "\n")
    }

    func start() {
        guard canStart, let archive else { return }
        stopPlayback()
        observation?.cancel()
        meterObservation?.cancel()
        draftObservation?.cancel()
        streamingDrafts = []
        audioLevels.levels = [:]
        summaryTask?.cancel()
        preparationStageTask?.cancel()
        segments = []
        summary = ""
        assistantState = AssistantState()
        waveforms = [:]
        unavailableAudio = []
        issue = nil
        recordingSaveState = .unsaved
        preparationStage = .idle
        isStarting = true
        isSummarizing = false
        let transcriptionProvider = currentTranscriptionProvider
        let configuredModel = UserDefaults.standard.string(forKey: SettingsKey.onlineTranscriptionModel) ?? ""
        let transcriptionModel = SiliconFlowSpeechRecognizer.supportedModels.contains(configuredModel) ? configuredModel : SiliconFlowSpeechRecognizer.modelID
        let recognizer = SiliconFlowSpeechRecognizer(apiKeyProvider: {
            try await CredentialReader().read(account: SummaryProvider.siliconFlow.rawValue)
        }, modelID: transcriptionModel)
        var glossaryEntries = TranscriptionGlossary.entries(from: UserDefaults.standard.string(forKey: SettingsKey.glossary) ?? "")
        glossaryEntries.append(contentsOf: speakerContacts.map(\.name))
        let glossary = TranscriptionGlossary(entries: glossaryEntries)
        let speakerStreamFactory: (any OnlineSpeakerConnectionFactory)?
        let streamingModel: String
        switch transcriptionProvider {
        case .tencent:
            speakerStreamFactory = TencentSpeakerConnectionFactory(credentialsProvider: {
                try await CredentialReader().tencentCredentials()
            })
            streamingModel = "16k_zh_en_speaker_2.0"
        case .qwenASR:
            speakerStreamFactory = QwenASRConnectionFactory(credentialsProvider: {
                try await CredentialReader().qwenCredentials()
            }, vocabulary: QwenASRRunTask.vocabulary(from: glossary.terms))
            streamingModel = QwenASRRunTask.modelID
        case .online:
            speakerStreamFactory = nil
            streamingModel = transcriptionModel
        }
        let assistantProvider = SummaryProvider.active(for: UserDefaults.standard.string(forKey: SettingsKey.summaryProvider))
        let assistantModelKey: String
        switch assistantProvider {
        case .openRouter: assistantModelKey = SettingsKey.openRouterModel
        case .siliconFlow: assistantModelKey = SettingsKey.siliconFlowModel
        }
        let assistantModel = assistantProvider.selectedModel(UserDefaults.standard.string(forKey: assistantModelKey))
        let coreMode = MeetingScribeCore.MeetingMode(rawValue: mode.rawValue) ?? .online
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        func trimmedContext(_ value: String) -> String? {
            let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return clean.isEmpty ? nil : clean
        }
        let meetingBackground = trimmedContext(self.meetingBackground)
        let meetingGoals = trimmedContext(self.meetingGoals)
        let capture = NativeAudioCapture(includeSystemAudio: systemAudioEnabled, microphoneUID: microphoneUID.isEmpty ? nil : microphoneUID)
        activeCapture = capture
        let speechSeparator: (any SpeechSeparating)? = UserDefaults.standard.bool(forKey: SettingsKey.speechSeparationEnabled)
            ? LazySpeechSeparator() : nil
        let session = RecordingSession(
            title: name.isEmpty ? "新会议" : name, mode: coreMode,
            capture: capture,
            recognizer: recognizer, archive: archive,
            recordingSettings: MeetingRecordingSettings(transcriptionModel: streamingModel,
                systemAudioEnabled: coreMode == .online && systemAudioEnabled,
                assistantProvider: assistantProvider.rawValue,
                assistantModel: assistantModel,
                transcriptionProvider: transcriptionProvider.rawValue),
            speakerStreamFactory: speakerStreamFactory,
            glossary: glossary,
            speechSeparator: speechSeparator,
            background: meetingBackground,
            goals: meetingGoals
        )
        recording = session
        preparationStageTask = Task { [weak self] in
            while !Task.isCancelled {
                let stage = await session.preparationStage
                guard let self, self.recording === session else { return }
                self.preparationStage = stage
                if self.record?.phase == .loading { self.status = self.preparationStageTitle }
                if [.ready, .failed, .cancelled].contains(stage) { return }
                try? await Task.sleep(nanoseconds: 80_000_000)
            }
        }
        let scope = KnowledgeScope(documentIDs: selectedDocumentIDs, projectIDs: selectedKnowledgeProjectIDs)
        let preferences = currentAssistantPreferences
        startTask = Task { [weak self] in
            let id = await session.record.id
            self?.meetingScopes[id] = scope
            self?.meetingPreferences[id] = preferences
            let updates = await session.updates()
            guard self?.recording === session else { return }
            self?.observation = Task { [weak self] in
                for await record in updates {
                    guard !Task.isCancelled, self?.recording === session else { return }
                    let resolved = await self?.speakerDirectory?.resolve(record) ?? record
                    guard !Task.isCancelled, self?.recording === session else { return }
                    self?.recordingSaveState = await session.saveState
                    self?.apply(resolved)
                    if let error = await session.errorMessage, self?.recording === session { self?.issue = error }
                }
            }
            let meters = await session.meterUpdates()
            self?.meterObservation = Task { [weak self] in
                for await levels in meters {
                    guard !Task.isCancelled, self?.recording === session else { return }
                    self?.audioLevels.levels = levels
                }
            }
            let drafts = await session.streamingDraftUpdates()
            self?.draftObservation = Task { [weak self] in
                for await values in drafts {
                    guard !Task.isCancelled, self?.recording === session else { return }
                    self?.streamingDrafts = values
                }
            }
            do { try await session.start() }
            catch is CancellationError {}
            catch { if self?.recording === session { self?.issue = RecordingFailureMessage.userFacing(error.localizedDescription) } }
            let finalStage = await session.preparationStage
            if self?.recording === session {
                self?.preparationStage = finalStage
                self?.isStarting = false
                self?.preparationStageTask?.cancel()
            }
        }
    }

    func cancelPreparation() {
        let session = recording
        startTask?.cancel()
        preparationStageTask?.cancel()
        isStarting = false
        preparationStage = .cancelled
        Task { await session?.cancel() }
    }

    func stop() {
        guard let recording else { return }
        Task { _ = await recording.stop() }
    }

    func retrySource(_ source: MeetingScribeCore.AudioSource) async {
        guard let recording else { return }
        if source == .microphone { activeCapture?.selectMicrophone(microphoneUID.isEmpty ? nil : microphoneUID) }
        do { try await recording.retrySource(source) }
        catch { issue = "音源尚未恢复：\(error.localizedDescription)。可以检查设备后再次重试，或停止并审阅已保存内容。" }
    }

    func dismissIssue() { issue = nil }

    func checkMicrophone() {
        guard !isRecording, !isPreparing, !isTestingAudio else { return }
        let capture = NativeAudioCapture(includeSystemAudio: false, microphoneUID: microphoneUID.isEmpty ? nil : microphoneUID)
        testCapture = capture
        isTestingAudio = true
        audioLevels.levels = [:]
        audioTest = Task {
            do {
                let packets = try await capture.start(mode: .inPerson)
                audioTestTimeout = Task {
                    do { try await Task.sleep(for: .seconds(10)); await capture.stop() } catch {}
                }
                for try await packet in packets {
                    guard !Task.isCancelled, testCapture === capture else { break }
                    if !packet.samples.isEmpty {
                        audioLevels.levels[.microphone] = Float(sqrt(packet.samples.reduce(Double(0)) { $0 + Double($1) * Double($1) } / Double(packet.samples.count)))
                    }
                }
            } catch is CancellationError {} catch { issue = "麦克风检查失败：\(error.localizedDescription)" }
            await capture.stop()
            if testCapture === capture { testCapture = nil; isTestingAudio = false; audioLevels.levels = [:] }
        }
    }

    func stopAudioTest() {
        audioTest?.cancel()
        audioTestTimeout?.cancel()
        let capture = testCapture
        Task { await capture?.stop() }
    }

    func refreshAudioInputs() {
        availableInputs = AudioInputDevices.available()
        defaultInputName = AudioInputDevices.defaultName().map { "系统默认 · \($0)" } ?? "系统默认麦克风（未发现可用设备）"
    }

    func newMeeting() {
        guard !isRecording, !isPreparing else { return }
        guard unsubmittedEditorIDs.isEmpty else { issue = "还有未提交的纪要修改，请先保存或取消编辑。"; return }
        guard !hasUnsavedChanges else { issue = "还有内容尚未保存，请先重试保存。"; return }
        for task in assistantObservations.values { task.cancel() }
        assistantObservations.removeAll()
        cancelQuestion()
        pendingQuestion = ""
        questionUtteranceID = nil
        isSummarizing = false
        stopPlayback()
        observation?.cancel()
        meterObservation?.cancel()
        draftObservation?.cancel()
        streamingDrafts = []
        audioLevels.levels = [:]
        recording = nil
        recordingSaveState = .unsaved
        record = nil
        assistantState = AssistantState()
        segments = []
        summary = ""
        title = "新会议"
        meetingBackground = ""
        meetingGoals = ""
        status = "就绪"
        issue = nil
    }

    func refreshHistory() async {
        guard let archive else { return }
        let query = historyQuery
        let since = historySince
        let until = historyUntil
        do {
            let listing = try await archive.list(query: query, since: since, until: until)
            guard query == historyQuery, since == historySince, until == historyUntil else { return }
            if !historyMatches(listing.records) { history = listing.records }
            if listing.unreadableCount > 0 {
                let message = "有 \(listing.unreadableCount) 场会议暂时无法读取，其他记录仍可使用。原文件未改动。"
                if issue != message { issue = message }
            }
        } catch { issue = "无法读取会议记录：\(error.localizedDescription)" }
    }

    private func historyMatches(_ records: [MeetingRecord]) -> Bool {
        guard records.count == history.count else { return false }
        return zip(records, history).allSatisfy { fresh, cached in
            fresh.id == cached.id
                && fresh.revision == cached.revision
                && fresh.title == cached.title
                && fresh.phase == cached.phase
                && fresh.startedAt == cached.startedAt
                && fresh.endedAt == cached.endedAt
                && fresh.projectID == cached.projectID
                && fresh.audioRemovedAt == cached.audioRemovedAt
                && fresh.background == cached.background
                && fresh.goals == cached.goals
                && fresh.utterances.count == cached.utterances.count
        }
    }

    func openMeeting(_ id: UUID) async {
        guard let archive else { return }
        stopPlayback()
        let request = UUID()
        openingRequest = request
        do {
            let saved = try await archive.open(id)
            let resolved = await speakerDirectory?.resolve(saved.record) ?? saved.record
            let assistant = try await assistant(for: resolved)
            await assistant.refreshKnowledgeSources()
            let state = await assistant.snapshot()
            if state.revision > saved.assistant.revision {
                try await archive.saveAssistant(state, for: id)
                savedAssistantRevisions[id] = max(savedAssistantRevisions[id] ?? -1, state.revision)
            }
            guard openingRequest == request else { return }
            if resolved.audioRemovedAt != nil { invalidateAudio([resolved.id]) }
            openedRecord = resolved
            openedAssistantState = state
        }
        catch { issue = "无法打开会议：\(error.localizedDescription)" }
    }

    func reviewMeeting(_ id: UUID) async -> Bool {
        guard unsubmittedEditorIDs.isEmpty else { issue = "还有未提交的纪要修改，请先保存或取消编辑。"; return false }
        guard !isRecording, !isPreparing, !hasUnsavedChanges else { return false }
        await openMeeting(id)
        guard let saved = openedRecord, saved.id == id, !isRecording, !isPreparing, !hasUnsavedChanges else { return false }
        newMeeting()
        recordingSaveState = .saved
        assistantState = openedAssistantState
        selectedDocumentIDs = openedAssistantState.knowledgeScope.documentIDs
        selectedKnowledgeProjectIDs = openedAssistantState.knowledgeScope.projectIDs
        selectedProjectID = saved.projectID
        autonomousMinutesEnabled = openedAssistantState.preferences.minutesEnabled
        automaticQuestionsEnabled = openedAssistantState.preferences.questionsEnabled
        remindersEnabled = openedAssistantState.preferences.remindersEnabled
        lessDistraction = openedAssistantState.preferences.distraction == .less
        submittedSpeech[id] = saved.utterances
        meetingScopes[id] = openedAssistantState.knowledgeScope
        meetingPreferences[id] = openedAssistantState.preferences
        apply(saved)
        return true
    }

    func recoverOpenedMeeting() async {
        pendingUserWrites += 1
        defer { pendingUserWrites -= 1 }
        guard let id = openedRecord?.id, let archive,
              !(id == record?.id && (isRecording || isPreparing)) else { return }
        do {
            openedRecord = try await archive.recover(id)
            await refreshHistory()
        } catch { issue = "无法恢复会议：\(error.localizedDescription)" }
    }

    func retryTranscription(_ issueID: UUID, meetingID: UUID) async {
        guard let archive, !retryingTranscriptionIDs.contains(issueID),
              !(meetingID == record?.id && (isRecording || isPreparing)) else { return }
        retryingTranscriptionIDs.insert(issueID)
        pendingUserWrites += 1
        defer { retryingTranscriptionIDs.remove(issueID); pendingUserWrites -= 1 }
        do {
            let configuredModel = UserDefaults.standard.string(forKey: SettingsKey.onlineTranscriptionModel) ?? ""
            let modelID = SiliconFlowSpeechRecognizer.supportedModels.contains(configuredModel) ? configuredModel : SiliconFlowSpeechRecognizer.modelID
            let recognizer = SiliconFlowSpeechRecognizer(apiKeyProvider: {
                try await CredentialReader().read(account: SummaryProvider.siliconFlow.rawValue)
            }, modelID: modelID)
            let saved = try await archive.retryTranscription(issueID: issueID, in: meetingID, recognizer: recognizer)
            let resolved = await speakerDirectory?.resolve(saved) ?? saved
            if record?.id == meetingID { apply(resolved) }
            if openedRecord?.id == meetingID { openedRecord = resolved }
            await refreshHistory()
        } catch { issue = "重新转录未完成，原音和已有记录均已保留：\(error.localizedDescription)" }
    }

    func archiveMeeting(_ id: UUID) async {
        let project: UUID?
        if id == record?.id {
            project = selectedProjectID
        } else if openedRecord?.id == id {
            project = openedRecord?.projectID
        } else {
            project = (try? await archive?.load(id))?.projectID
        }
        await archiveMeeting(id, projectID: project)
    }

    func archiveMeeting(_ id: UUID, projectID: UUID?) async {
        pendingUserWrites += 1
        defer { pendingUserWrites -= 1 }
        guard let archive else { return }
        guard id != record?.id || !hasUnsavedChanges else { issue = "请先保存尚未写入的内容，再完成归档。"; return }
        do {
            let saved = try await archive.finalize(id, projectID: projectID)
            let resolved = await speakerDirectory?.resolve(saved) ?? saved
            if record?.id == id { apply(resolved) }
            if openedRecord?.id == id { openedRecord = resolved }
            await refreshHistory()
        } catch { issue = "归档失败：\(error.localizedDescription)" }
    }

    private func apply(_ record: MeetingRecord) {
        if self.record?.id == record.id, (self.record?.revision ?? 0) > (record.revision ?? 0) { return }
        self.record = record
        segments = record.utterances.map {
            TranscriptSegment(
                id: $0.id, text: $0.text, start: $0.start, end: $0.end,
                speaker: SpeakerLabel(id: $0.speaker.id == "remote" ? "other" : $0.speaker.id, displayName: $0.speaker.name),
                source: AudioSource(rawValue: $0.source.rawValue) ?? .microphone
            )
        }
        switch record.phase {
        case .preparing: status = "就绪"
        case .loading: status = preparationStageTitle
        case .recording: status = hasSaveFailure ? "正在记录 · 有内容待保存" : "正在记录 · 音频保存在本机"
        case .finishing: status = "正在处理最后的发言…"
        case .review: status = recordingSaveState == .saved ? "已停止 · \(segments.count) 段发言已保存" : "已停止 · 有内容尚未保存"
        case .archived: status = "会议已归档"
        case .cancelled: status = "已取消准备"
        case .failed: status = "启动失败，请检查音源或模型设置"
        }
        if [.review, .archived, .failed].contains(record.phase) {
            Task { [weak self] in await self?.refreshHistory() }
        }
        if !isPreparingToQuit, (!record.utterances.isEmpty || !(submittedSpeech[record.id] ?? []).isEmpty),
           submittedSpeech[record.id] != record.utterances {
            submittedSpeech[record.id] = record.utterances
            enqueueAssistance(record)
        }
    }

    func loadWaveform(for segment: TranscriptSegment) async {
        guard let record, let utterance = record.utterances.first(where: { $0.id == segment.id }) else { return }
        await loadWaveform(utterance, in: record.id)
    }

    func loadWaveform(_ utterance: Utterance, in meetingID: UUID) async {
        let key = SpeechClipKey(utterance, in: meetingID)
        guard waveforms[key] == nil, !isAudioUnavailable(key), let archive else { return }
        do {
            let peaks = try await archive.waveform(for: utterance, in: meetingID)
            guard !removedAudioMeetings.contains(meetingID) else { return }
            waveforms[key] = peaks
        } catch {
            unavailableAudio.insert(key)
        }
    }

    func isAudioUnavailable(_ key: SpeechClipKey) -> Bool {
        removedAudioMeetings.contains(key.meetingID) || unavailableAudio.contains(key)
    }

    func retryAudio(_ utterance: Utterance, in meetingID: UUID) async {
        guard !removedAudioMeetings.contains(meetingID) else { return }
        let key = SpeechClipKey(utterance, in: meetingID)
        unavailableAudio.remove(key)
        waveforms[key] = nil
        await loadWaveform(utterance, in: meetingID)
    }

    func togglePlayback(_ segment: TranscriptSegment) {
        guard let record, let utterance = record.utterances.first(where: { $0.id == segment.id }) else { return }
        togglePlayback(utterance, in: record.id)
    }

    func togglePlayback(_ utterance: Utterance, in meetingID: UUID) {
        let key = SpeechClipKey(utterance, in: meetingID)
        if playingClip == key, player != nil {
            toggleCurrentPlayback()
            return
        }
        guard let archive else { return }
        let request = UUID()
        playbackRequest = request
        Task {
            do {
                let url = try await archive.playableClip(for: utterance, in: meetingID)
                guard playbackRequest == request else { return }
                player?.stop()
                let output = try AVAudioPlayer(contentsOf: url)
                let observer = NativePlaybackObserver { [weak self] success in
                    guard let self, self.playbackRequest == request else { return }
                    self.stopPlayback()
                    if !success { self.issue = "这段语音未能播放完成，请重新回听。" }
                }
                output.delegate = observer
                output.prepareToPlay()
                guard output.play() else { throw ArchiveError.audioUnavailable }
                player = output
                playbackObserver = observer
                playbackCaption = "回听 · \(utterance.speaker.name) · \(formatTime(utterance.start))"
                playingClip = key
            } catch { issue = "无法播放这段语音：\(error.localizedDescription)" }
        }
    }

    func stopPlayback() {
        playbackRequest = UUID()
        player?.stop()
        player = nil
        playbackObserver = nil
        playbackCaption = ""
        playingClip = nil
    }

    func toggleCurrentPlayback() {
        guard let player else { return }
        if player.isPlaying { player.pause() } else if !player.play() { issue = "无法继续回听，请重新选择片段。" }
        objectWillChange.send()
    }

    private func invalidateAudio(_ ids: [UUID]) {
        removedAudioMeetings.formUnion(ids)
        if let playingMeetingID, removedAudioMeetings.contains(playingMeetingID) { stopPlayback() }
        waveforms = waveforms.filter { !removedAudioMeetings.contains($0.key.meetingID) }
    }

    func generateSummary() {
        guard let record, !record.utterances.isEmpty else { return }
        enqueueAssistance(record, forceRefresh: true)
    }

    private func assistant(for record: MeetingRecord) async throws -> MeetingAssistant {
        if let existing = assistants[record.id] { observeAssistant(existing, for: record.id); return existing }
        let restored = try await archive?.loadAssistant(for: record.id) ?? AssistantState()
        if archive != nil {
            savedAssistantRevisions[record.id] = max(savedAssistantRevisions[record.id] ?? -1, restored.revision)
        }
        if let existing = assistants[record.id] { observeAssistant(existing, for: record.id); return existing }
        let assistant = MeetingAssistant(model: assistantModel, knowledgeLibrary: knowledgeLibrary, initialState: restored, initialMeeting: record)
        assistants[record.id] = assistant
        observeAssistant(assistant, for: record.id)
        return assistant
    }

    private func observeAssistant(_ assistant: MeetingAssistant, for id: UUID) {
        guard assistantObservations[id] == nil else { return }
        assistantObservations[id] = Task { [weak self] in
            let updates = await assistant.updates()
            for await _ in updates {
                guard !Task.isCancelled, let self else { return }
                do { try await publishAssistant(assistant, for: id) }
                catch { issue = "辅助内容尚未保存，请检查存储后重试。" }
            }
        }
    }

    private func enqueueAssistance(_ snapshot: MeetingRecord, forceRefresh: Bool = false) {
        guard !isPreparingToQuit else { return }
        if forceRefresh { pendingFullRefresh.insert(snapshot.id) }
        pendingAssistance[snapshot.id] = snapshot
        guard assistantTasks[snapshot.id] == nil else { return }
        assistantTasks[snapshot.id] = Task { [weak self] in
            guard let self else { return }
            defer {
                assistantTasks[snapshot.id] = nil
                if record?.id == snapshot.id { isSummarizing = false }
                if !isPreparingToQuit, let pending = pendingAssistance[snapshot.id] { enqueueAssistance(pending) }
            }
            while !Task.isCancelled, let next = pendingAssistance.removeValue(forKey: snapshot.id) {
                do {
                    let assistant = try await assistant(for: next)
                    if let scope = meetingScopes[next.id] { await assistant.setKnowledgeScope(scope) }
                    if let preferences = meetingPreferences[next.id] { await assistant.setPreferences(preferences) }
                    if record?.id == next.id { isSummarizing = true }
                    let fullRefresh = pendingFullRefresh.remove(next.id) != nil
                    await assistant.observe(next, forceRefresh: fullRefresh)
                    guard !Task.isCancelled else { break }
                    try await publishAssistant(assistant, for: next.id)
                } catch { issue = "无法保存辅助内容：\(error.localizedDescription)" }
            }
        }
    }

    private func publishAssistant(_ assistant: MeetingAssistant, for id: UUID) async throws {
        let state = await assistant.snapshot()
        if record?.id == id, state.revision > assistantState.revision { assistantState = state }
        if openedRecord?.id == id, state.revision > openedAssistantState.revision { openedAssistantState = state }
        let alreadySaved = savedAssistantRevisions[id] ?? -1
        guard state.revision > alreadySaved else {
            if unsavedAssistantIDs.contains(id) { unsavedAssistantIDs.remove(id) }
            if failedAssistantIDs.contains(id) { failedAssistantIDs.remove(id) }
            return
        }
        if !unsavedAssistantIDs.contains(id) { unsavedAssistantIDs.insert(id) }
        do {
            guard let archive else { throw CocoaError(.fileNoSuchFile) }
            try await archive.saveAssistant(state, for: id)
            savedAssistantRevisions[id] = max(alreadySaved, state.revision)
            let latest = await assistant.snapshot()
            if latest.revision <= (savedAssistantRevisions[id] ?? -1) {
                if unsavedAssistantIDs.contains(id) { unsavedAssistantIDs.remove(id) }
                if failedAssistantIDs.contains(id) { failedAssistantIDs.remove(id) }
            }
        } catch {
            if state.revision > (savedAssistantRevisions[id] ?? -1), !failedAssistantIDs.contains(id) {
                failedAssistantIDs.insert(id)
            }
            throw error
        }
    }

    func retrySaving() async {
        guard !isRetryingSave else { return }
        isRetryingSave = true
        defer { isRetryingSave = false }
        if let recording {
            do { try await recording.retrySaving() } catch { issue = "会议仍未保存，请检查存储后重试。" }
            recordingSaveState = await recording.saveState
        }
        let pending = unsavedAssistantIDs
        for id in pending {
            guard let assistant = assistants[id] else { continue }
            do { try await publishAssistant(assistant, for: id) } catch { issue = "纪要仍未保存，请检查存储后重试。" }
        }
        if !hasUnsavedChanges { issue = nil; await refreshHistory() }
    }

    func setEditorDirty(_ id: UUID, _ dirty: Bool) {
        if dirty { unsubmittedEditorIDs.insert(id) } else { unsubmittedEditorIDs.remove(id) }
    }

    func cancelTermination() {
        isPreparingToQuit = false
        terminationIssue = nil
        if let record, !record.utterances.isEmpty { enqueueAssistance(record, forceRefresh: true) }
    }

    func prepareForTermination() async -> Bool {
        isPreparingToQuit = true
        terminationIssue = nil
        stopPlayback()
        audioTest?.cancel()
        audioTestTimeout?.cancel()
        await testCapture?.stop()
        testCapture = nil
        isTestingAudio = false
        audioLevels.levels = [:]
        startTask?.cancel()
        questionTask?.cancel()
        questionRequest = UUID()
        isAsking = false
        summaryTask?.cancel()
        for task in assistantTasks.values { task.cancel() }
        for task in assistanceRetryTasks.values { task.cancel() }
        pendingAssistance.removeAll()
        isSummarizing = false
        var saved = true
        if let recording {
            do {
                let checkpoint = try await recording.prepareForTermination()
                recordingSaveState = await recording.saveState
                let resolved = await speakerDirectory?.resolve(checkpoint) ?? checkpoint
                apply(resolved)
            } catch {
                recordingSaveState = await recording.saveState
                terminationIssue = "会议尚未保存，请返回应用重试保存或导出。"
                saved = false
            }
        }
        let deadline = ContinuousClock.now.advanced(by: .seconds(10))
        while pendingUserWrites > 0, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(50))
        }
        if pendingUserWrites > 0 {
            terminationIssue = "还有保存操作尚未完成，请返回应用等待完成或重试。"
            saved = false
        }
        for (id, assistant) in assistants {
            await assistant.cancelQuestion()
            do { try await publishAssistant(assistant, for: id) }
            catch { terminationIssue = "纪要尚未保存，请返回应用重试保存或导出。"; saved = false }
        }
        if !unsubmittedEditorIDs.isEmpty {
            terminationIssue = "编辑器中还有尚未提交的修改，请返回保存修改或取消编辑。"
            saved = false
        }
        return saved && !hasUnsavedChanges
    }

    func ask(_ text: String, selectedUtteranceID: UUID? = nil) {
        guard let snapshot = record else { return }
        questionTask?.cancel()
        let requestID = UUID()
        questionRequest = requestID
        pendingQuestion = text
        isAsking = true
        questionTask = Task {
            defer { if questionRequest == requestID { isAsking = false } }
            do {
                let assistant = try await assistant(for: snapshot)
                guard questionRequest == requestID, !Task.isCancelled else { return }
                if let scope = meetingScopes[snapshot.id] { await assistant.setKnowledgeScope(scope) }
                guard questionRequest == requestID, !Task.isCancelled else { return }
                await assistant.ask(text, in: snapshot, selectedUtteranceID: selectedUtteranceID, requestID: requestID)
                try await publishAssistant(assistant, for: snapshot.id)
            } catch { if questionRequest == requestID, !Task.isCancelled { issue = error.localizedDescription } }
        }
    }

    func retryAssistance(_ id: UUID) {
        guard let snapshot = record, assistanceRetryTasks[id] == nil, !isPreparingToQuit else { return }
        assistanceRetryTasks[id] = Task { [weak self] in
            guard let self else { return }
            defer { assistanceRetryTasks[id] = nil }
            do {
                let assistant = try await assistant(for: snapshot)
                await assistant.retryAssistance(id, in: snapshot)
                guard !Task.isCancelled else { return }
                try await publishAssistant(assistant, for: snapshot.id)
            } catch { issue = "无法重新准备答案：\(error.localizedDescription)" }
        }
    }

    func cancelQuestion() {
        guard let record else { return }
        let requestID = questionRequest
        questionTask?.cancel()
        questionRequest = UUID()
        isAsking = false
        Task {
            guard let assistant = assistants[record.id] else { return }
            await assistant.cancelQuestion(requestID: requestID)
            try? await publishAssistant(assistant, for: record.id)
        }
    }

    func editNote(_ id: UUID, text: String, meetingID: UUID) async {
        pendingUserWrites += 1
        defer { pendingUserWrites -= 1 }
        do {
            let meeting = try await archive?.load(meetingID)
            guard let meeting else { return }
            let assistant = try await assistant(for: meeting)
            try await assistant.editNote(id, text: text)
            try await publishAssistant(assistant, for: meetingID)
        } catch { issue = "无法保存修订：\(error.localizedDescription)" }
    }

    func saveNote(_ id: UUID, text: String, owner: UUID?, due: String?, confirmed: Bool, completed: Bool, meetingID: UUID) async -> Bool {
        pendingUserWrites += 1
        defer { pendingUserWrites -= 1 }
        do {
            guard let meeting = try await meeting(meetingID) else { return false }
            let assistant = try await assistant(for: meeting)
            try await assistant.editNote(id, text: text)
            if await assistant.snapshot().notes.first(where: { $0.id == id })?.kind == .action {
                try await assistant.updateTask(id, ownerUtteranceID: owner, due: due, confirmed: confirmed, completed: completed)
            } else if confirmed { try await assistant.confirmNote(id) }
            try await publishAssistant(assistant, for: meetingID)
            return true
        } catch {
            issue = error is WorkspaceError ? error.localizedDescription : "修改尚未保存，请检查本机存储后重试。内容仍保留在当前应用中。"
            return false
        }
    }

    func acceptNoteUpdate(_ id: UUID, meetingID: UUID) async -> Bool {
        pendingUserWrites += 1
        defer { pendingUserWrites -= 1 }
        do {
            guard let meeting = try await archive?.load(meetingID) else { return false }
            let assistant = try await assistant(for: meeting)
            try await assistant.acceptNoteUpdate(id)
            try await publishAssistant(assistant, for: meetingID)
            return true
        } catch { issue = error.localizedDescription; return false }
    }

    func rejectNoteUpdate(_ id: UUID, meetingID: UUID) async -> Bool {
        pendingUserWrites += 1
        defer { pendingUserWrites -= 1 }
        do {
            guard let meeting = try await archive?.load(meetingID) else { return false }
            let assistant = try await assistant(for: meeting)
            try await assistant.dismissNoteUpdate(id)
            try await publishAssistant(assistant, for: meetingID)
            return true
        } catch { issue = error.localizedDescription; return false }
    }

    func dismissAssistance(_ id: UUID) async {
        pendingUserWrites += 1
        defer { pendingUserWrites -= 1 }
        guard let record, let assistant = assistants[record.id] else { return }
        await assistant.dismissAssistance(id)
        do { try await publishAssistant(assistant, for: record.id) } catch { issue = error.localizedDescription }
    }

    func markAsked(_ id: UUID) async {
        pendingUserWrites += 1
        defer { pendingUserWrites -= 1 }
        guard let record, let assistant = assistants[record.id] else { return }
        await assistant.markAsked(id)
        do { try await publishAssistant(assistant, for: record.id) } catch { issue = error.localizedDescription }
    }

    var currentAssistantPreferences: AssistantPreferences {
        AssistantPreferences(minutesEnabled: autonomousMinutesEnabled, questionsEnabled: automaticQuestionsEnabled, remindersEnabled: remindersEnabled, distraction: lessDistraction ? .less : .moderate)
    }

    func assistantPreferencesChanged() async {
        pendingUserWrites += 1
        defer { pendingUserWrites -= 1 }
        guard let record else { return }
        let preferences = currentAssistantPreferences
        meetingPreferences[record.id] = preferences
        do {
            let assistant = try await assistant(for: record)
            await assistant.setPreferences(preferences)
            try await publishAssistant(assistant, for: record.id)
        } catch { issue = error.localizedDescription }
    }

    func setSuggestionsPaused(_ paused: Bool) async {
        pendingUserWrites += 1
        defer { pendingUserWrites -= 1 }
        guard let record else { return }
        do {
            let assistant = try await assistant(for: record)
            await assistant.setSuggestionsPaused(paused)
            try await publishAssistant(assistant, for: record.id)
        } catch { issue = error.localizedDescription }
    }

    func knowledgeScopeChanged() async {
        pendingUserWrites += 1
        defer { pendingUserWrites -= 1 }
        guard let record else { return }
        do {
            let assistant = try await assistant(for: record)
            let scope = KnowledgeScope(documentIDs: selectedDocumentIDs, projectIDs: selectedKnowledgeProjectIDs)
            meetingScopes[record.id] = scope
            await assistant.setKnowledgeScope(scope)
            try await publishAssistant(assistant, for: record.id)
        } catch { issue = error.localizedDescription }
    }

    func refreshKnowledge() async {
        guard let knowledgeLibrary else {
            if !knowledgeDocuments.isEmpty { knowledgeDocuments = [] }
            if !knowledgeProjects.isEmpty { knowledgeProjects = [] }
            return
        }
        var applied = false
        for _ in 0..<3 {
            let version = await knowledgeLibrary.currentSnapshotVersion
            if version == knowledgeSnapshotVersion { return }
            let documents = await knowledgeLibrary.list()
            let projects = await knowledgeLibrary.projects()
            let current = await knowledgeLibrary.currentSnapshotVersion
            guard current == version else { continue }
            knowledgeSnapshotVersion = version
            if !knowledgeDocumentsMatch(documents) { knowledgeDocuments = documents }
            if !knowledgeProjectsMatch(projects) { knowledgeProjects = projects }
            applied = true
            break
        }
        guard applied else { return }
        let cached = assistants
        for (id, assistant) in cached {
            let before = await assistant.snapshot().revision
            await assistant.refreshKnowledgeSources()
            let after = await assistant.snapshot().revision
            guard after != before else { continue }
            do { try await publishAssistant(assistant, for: id) }
            catch { issue = "无法保存依据更新状态：\(error.localizedDescription)" }
        }
    }

    private func knowledgeDocumentsMatch(_ documents: [KnowledgeDocument]) -> Bool {
        guard documents.count == knowledgeDocuments.count else { return false }
        return zip(documents, knowledgeDocuments).allSatisfy { fresh, cached in
            fresh.id == cached.id
                && fresh.title == cached.title
                && fresh.projectID == cached.projectID
                && fresh.status == cached.status
                && fresh.version == cached.version
                && fresh.issue == cached.issue
                && fresh.sourceMeetingID == cached.sourceMeetingID
                && fresh.passages.count == cached.passages.count
        }
    }

    private func knowledgeProjectsMatch(_ projects: [KnowledgeProject]) -> Bool {
        guard projects.count == knowledgeProjects.count else { return false }
        return zip(projects, knowledgeProjects).allSatisfy { $0.id == $1.id && $0.name == $1.name }
    }

    func createProject(_ name: String) async {
        pendingUserWrites += 1
        defer { pendingUserWrites -= 1 }
        do {
            let project = try await knowledgeLibrary?.createProject(name: name)
            await refreshKnowledge()
            if let project { selectedKnowledgeProjectIDs.insert(project.id) }
        } catch { issue = error.localizedDescription }
    }

    var selectedKnowledgeDocumentCount: Int {
        knowledgeDocuments.filter {
            $0.status == .ready && (selectedDocumentIDs.contains($0.id) || $0.projectID.map { selectedKnowledgeProjectIDs.contains($0) } == true)
        }.count
    }

    func assignKnowledge(_ id: UUID, projectID: UUID?) async {
        pendingUserWrites += 1
        defer { pendingUserWrites -= 1 }
        do {
            try await knowledgeLibrary?.assignDocument(id, to: projectID)
            await refreshKnowledge()
            await knowledgeScopeChanged()
        } catch { issue = error.localizedDescription }
    }

    func addConfirmedMinutesToKnowledge(_ id: UUID) async -> Bool {
        pendingUserWrites += 1
        defer { pendingUserWrites -= 1 }
        do {
            guard let meeting = try await meeting(id), let archive, let knowledgeLibrary else { return false }
            let state = try await archive.loadAssistant(for: id)
            _ = try await knowledgeLibrary.importConfirmedMinutes(meeting: meeting, assistant: state, projectID: meeting.projectID)
            await refreshKnowledge()
            return true
        } catch { issue = "未能收录，请先审阅并确认纪要：\(error.localizedDescription)"; return false }
    }

    func importKnowledge(_ urls: [URL], replacing id: UUID? = nil) async {
        pendingUserWrites += 1
        defer { pendingUserWrites -= 1 }
        guard let knowledgeLibrary else { return }
        importingNames = urls.map(\.lastPathComponent)
        defer { importingNames = [] }
        for url in urls {
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            do {
                let document = try await knowledgeLibrary.importFile(url, replacing: id)
                if let error = document.issue { issue = error }
            } catch { issue = "导入失败：\(error.localizedDescription)" }
        }
        await refreshKnowledge()
        await knowledgeScopeChanged()
    }

    func removeKnowledge(_ id: UUID) async {
        pendingUserWrites += 1
        defer { pendingUserWrites -= 1 }
        do {
            try await knowledgeLibrary?.remove(id)
            selectedDocumentIDs.remove(id)
            await refreshKnowledge()
            await knowledgeScopeChanged()
        } catch { issue = error.localizedDescription }
    }

    func resolveEvidence(_ id: UUID) async -> KnowledgeEvidence? { await knowledgeLibrary?.resolve(id) }

    func loadDataManagement() async {
        guard let archive else { return }
        do {
            retention = try await archive.retentionPolicy()
            invalidateAudio(try await archive.cleanExpiredAudio(at: Date()))
            let trash = try await archive.listTrash()
            trashedRecords = trash.records
            if trash.unreadableCount > 0 {
                issue = "回收站有 \(trash.unreadableCount) 条记录暂时无法读取，其他会议仍可恢复。原文件未改动。"
            }
        } catch { issue = "数据管理暂不可用：\(error.localizedDescription)" }
    }

    func setRetention(_ policy: AudioRetentionPolicy) async {
        pendingUserWrites += 1
        defer { pendingUserWrites -= 1 }
        do {
            try await archive?.setRetentionPolicy(policy)
            retention = policy
            invalidateAudio(try await archive?.cleanExpiredAudio(at: Date()) ?? [])
            await refreshHistory()
        } catch { issue = "无法更新清理规则：\(error.localizedDescription)" }
    }

    func trashMeeting(_ id: UUID) async {
        pendingUserWrites += 1
        defer { pendingUserWrites -= 1 }
        guard !(record?.id == id && (isPreparing || isRecording)) else { return }
        guard !unsavedAssistantIDs.contains(id), id != record?.id || !hasUnsavedChanges else {
            issue = "还有内容尚未保存，请先重试保存再删除会议。"; return
        }
        do {
            guard let archive else { return }
            cancelCachedMeetingWork(id)
            try await archive.moveToTrash(id)
            discardCachedMeetingState(id)
            if playingMeetingID == id { stopPlayback() }
            if record?.id == id { newMeeting() }
            await refreshHistory()
            await loadDataManagement()
        } catch { issue = "删除失败：\(error.localizedDescription)" }
    }

    func restoreMeeting(_ id: UUID) async {
        pendingUserWrites += 1
        defer { pendingUserWrites -= 1 }
        do {
            try await archive?.restoreFromTrash(id)
            await refreshHistory()
            await loadDataManagement()
        } catch { issue = "恢复失败：\(error.localizedDescription)" }
    }

    func permanentlyDeleteMeeting(_ id: UUID) async {
        pendingUserWrites += 1
        defer { pendingUserWrites -= 1 }
        do {
            guard let archive else { return }
            try await archive.permanentlyDeleteFromTrash(id)
            try await speakerDirectory?.removeAssociations(for: id)
            discardCachedMeetingState(id)
            await loadDataManagement()
        } catch { issue = "彻底删除失败：\(error.localizedDescription)" }
    }

    /// Stop all work that can retain a deleted meeting and remove its
    /// in-memory projections. The archive remains the source of truth; this
    /// prevents a late observer update from keeping a trashed meeting alive.
    private func discardCachedMeetingState(_ id: UUID) {
        cancelCachedMeetingWork(id)
        assistants[id] = nil
        savedAssistantRevisions[id] = nil
        pendingAssistance[id] = nil
        pendingFullRefresh.remove(id)
        submittedSpeech[id] = nil
        meetingScopes[id] = nil
        meetingPreferences[id] = nil
        unsavedAssistantIDs.remove(id)
        failedAssistantIDs.remove(id)
        removedAudioMeetings.remove(id)
        waveforms = waveforms.filter { $0.key.meetingID != id }
        unavailableAudio = unavailableAudio.filter { $0.meetingID != id }
        if openedRecord?.id == id {
            openedRecord = nil
            openedAssistantState = AssistantState()
        }
        if lastSpeakerUndo?.meetingID == id { lastSpeakerUndo = nil }
    }

    private func cancelCachedMeetingWork(_ id: UUID) {
        assistantTasks[id]?.cancel()
        assistantTasks[id] = nil
        assistantObservations[id]?.cancel()
        assistantObservations[id] = nil
        assistanceRetryTasks[id]?.cancel()
        assistanceRetryTasks[id] = nil
    }

    func removeMeetingAudio(_ id: UUID) async {
        pendingUserWrites += 1
        defer { pendingUserWrites -= 1 }
        guard !(record?.id == id && (isPreparing || isRecording || hasUnsavedChanges)), !unsavedAssistantIDs.contains(id) else {
            issue = "请先停止会议并保存内容，再清理录音。"; return
        }
        do {
            try await archive?.removeAudio(id, at: Date())
            removedAudioMeetings.insert(id)
            if playingMeetingID == id { stopPlayback() }
            if let updated = try await archive?.load(id) {
                let resolved = await speakerDirectory?.resolve(updated) ?? updated
                waveforms = waveforms.filter { $0.key.meetingID != id }
                if record?.id == id { apply(resolved) }
                if openedRecord?.id == id { openedRecord = resolved }
            }
        } catch { issue = "录音清理失败：\(error.localizedDescription)" }
    }

    func exportMeeting(_ id: UUID, to url: URL, format: MeetingExportFormat) async -> Bool {
        pendingUserWrites += 1
        defer { pendingUserWrites -= 1 }
        do {
            guard let record = try await meeting(id), let archive else { return false }
            let state: AssistantState
            if let assistant = assistants[id] { state = await assistant.snapshot() }
            else if self.record?.id == id { state = assistantState }
            else if openedRecord?.id == id { state = openedAssistantState }
            else { state = try await archive.loadAssistant(for: id) }
            try MeetingExporter().write(record: record, assistant: state, to: url, format: format)
            return true
        } catch { issue = "导出失败：\(error.localizedDescription)"; return false }
    }

    func meeting(_ id: UUID) async throws -> MeetingRecord? {
        if record?.id == id { return record }
        if openedRecord?.id == id { return openedRecord }
        guard let saved = try await archive?.load(id) else { return nil }
        return await speakerDirectory?.resolve(saved) ?? saved
    }

    func refreshContacts() async {
        speakerContacts = await speakerDirectory?.contacts() ?? []
        rememberedVoices = await speakerDirectory?.rememberedVoices() ?? []
        remoteVoices = await speakerDirectory?.remoteVoices() ?? []
    }

    private func remoteVoiceService() async throws -> TencentVoiceprintService {
        let credentials = try await CredentialReader().tencentCredentials()
        guard let credentials else { throw TencentSpeakerConnectionFactory.ConfigurationError.missingCredentials }
        return TencentVoiceprintService(credentials: credentials)
    }

    private func remoteVoiceSamples(_ utterance: Utterance, meetingID: UUID) async throws -> [Float] {
        guard let archive, let current = try await meeting(meetingID)?.utterances.first(where: { $0.id == utterance.id }),
              current.source == utterance.source, current.start == utterance.start, current.end == utterance.end,
              current.end - current.start >= 3, current.end - current.start <= 30 else { throw VoiceReferenceError.insufficientQuality }
        return try await archive.audioSamples(for: current, in: meetingID)
    }

    func enrollRemoteVoice(_ utterance: Utterance, meetingID: UUID, contactID: UUID,
                           service: (any RemoteVoiceEnrolling)? = nil) async throws {
        pendingUserWrites += 1
        defer { pendingUserWrites -= 1 }
        guard let speakerDirectory else { throw WorkspaceError.invalidTransition }
        let samples = try await remoteVoiceSamples(utterance, meetingID: meetingID)
        let selected: any RemoteVoiceEnrolling
        if let service { selected = service } else { selected = try await remoteVoiceService() }
        _ = try await speakerDirectory.enrollRemoteVoice(contactID: contactID, samples: samples, groupID: "meeting_scribe", using: selected)
        await refreshContacts()
    }

    func matchRemoteVoice(_ utterance: Utterance, meetingID: UUID) async throws -> [RemoteVoiceContactCandidate] {
        guard let speakerDirectory else { throw WorkspaceError.invalidTransition }
        let samples = try await remoteVoiceSamples(utterance, meetingID: meetingID)
        let service = try await remoteVoiceService()
        return try await speakerDirectory.remoteVoiceCandidates(samples: samples, groupID: "meeting_scribe", using: service)
    }

    func deleteRemoteVoice(_ id: UUID, service: (any RemoteVoiceDeleting)? = nil) async throws {
        pendingUserWrites += 1
        defer { pendingUserWrites -= 1 }
        guard let speakerDirectory else { throw WorkspaceError.invalidTransition }
        let selected: any RemoteVoiceDeleting
        if let service { selected = service } else { selected = try await remoteVoiceService() }
        do {
            try await speakerDirectory.forgetRemoteVoice(id, using: selected)
            await refreshContacts()
        } catch {
            await refreshContacts()
            throw error
        }
    }

    func clearConfirmedDeletedRemoteVoice(_ id: UUID) async throws {
        pendingUserWrites += 1
        defer { pendingUserWrites -= 1 }
        guard let speakerDirectory else { throw WorkspaceError.invalidTransition }
        try await speakerDirectory.clearConfirmedDeletedRemoteVoice(id)
        await refreshContacts()
    }

    func forgetVoice(_ id: UUID) async {
        pendingUserWrites += 1
        defer { pendingUserWrites -= 1 }
        do {
            try await speakerDirectory?.forgetVoice(id)
            await refreshContacts()
        } catch { issue = "无法删除声纹参考：\(error.localizedDescription)" }
    }

    func createContact(_ name: String) async -> SpeakerContact? {
        pendingUserWrites += 1
        defer { pendingUserWrites -= 1 }
        do {
            let contact = try await speakerDirectory?.createContact(name: name)
            await refreshContacts()
            return contact
        } catch { issue = error.localizedDescription; return nil }
    }

    func associateSpeaker(meetingID: UUID, utteranceID: UUID, contactID: UUID, scope: SpeakerLinkScope) async -> Bool {
        pendingUserWrites += 1
        defer { pendingUserWrites -= 1 }
        do {
            guard let snapshot = try await meeting(meetingID), let speakerDirectory else { return false }
            let result = try await speakerDirectory.associate(snapshot, utteranceID: utteranceID, contactID: contactID, scope: scope)
            let latest = try await meeting(meetingID) ?? snapshot
            let resolved = await speakerDirectory.resolve(latest)
            if record?.id == meetingID { apply(resolved) }
            if openedRecord?.id == meetingID { openedRecord = resolved }
            lastSpeakerUndo = (result.undoID, meetingID)
            return true
        } catch { issue = "身份关联失败：\(error.localizedDescription)"; return false }
    }

    func undoSpeakerAssociation() async {
        pendingUserWrites += 1
        defer { pendingUserWrites -= 1 }
        guard let lastSpeakerUndo else { return }
        do {
            guard let snapshot = try await meeting(lastSpeakerUndo.meetingID), let speakerDirectory else { return }
            let restored = try await speakerDirectory.undo(lastSpeakerUndo.id, in: snapshot)
            if record?.id == restored.id { apply(restored) }
            if openedRecord?.id == restored.id { openedRecord = restored }
            self.lastSpeakerUndo = nil
        } catch { issue = error.localizedDescription }
    }
}

func formatTime(_ time: TimeInterval) -> String {
    guard time.isFinite, time < Double(Int.max) else { return "--:--" }
    let total = max(0, Int(time))
    return String(format: "%02d:%02d", total / 60, total % 60)
}
