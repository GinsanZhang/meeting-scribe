# 第一阶段验收证据矩阵

日期：2026-12-01。本文把 [验收场景](acceptance-scenarios.md) 与当前可复核证据对齐；“已覆盖”表示自动化或隔离 QA 已验证行为，不等于真实设备、真人声纹或真实模型质量已经通过。

**2026-12-04 更新：**下表中涉及本地 Whisper、SpeakerKit 或本地辅助模型的历史证据不证明当前在线工作流已通过。当前在线转录的合成语音和失败片段重试已验证；腾讯云多人自动区分与手动发起的跨会议声纹候选为实验性实现，目前仅经模拟服务测试。最新状态见 [开发状态](development-status.md)。

| 场景 | 当前证据 | 状态 | 尚缺的验收门槛 |
|---|---|---|---|
| A-01 会话生命周期 | `observersSeePreparationRecordingAndFinalReview`、`cancellingModelPreparationCannotStartCaptureLater`、`recordingStopsWithBothSourcesTranscribedAndSaved` | 行为已覆盖 | 真实设备连续开始/停止两场会议 |
| A-02 权限、音源、模型失败 | `waitingForDevicePermissionIsNotShownAsRecording`、`preparationReportsTheModelCheckpointBeforeAudioSourcesAreStarted`、`aMissingTranscriptionModelProducesAnActionableSavedFailure` | 行为已覆盖 | 系统权限拒绝与真实音源不可用 |
| A-03 双音源、重叠与窗口 | `overlappingMicrophoneAndRemoteSpeechAreBothKept`、`overlappingRecognitionWindowsDoNotRepeatTheSameSpeech`、`longerAudioContextRevisesEarlierSpeechWithoutChangingItsIdentityOrRepeatingIt` | 合成行为已覆盖 | 真实双音源时间对齐与长会资源 |
| A-04 录制中回听 | `utteranceAudioIsRecoveredFromTheCorrectSourceAndTimeRange`、`aSpeechSnippetProducesAnAudioFileTheMacPlayerCanRead`；隔离 QA 已验证播放/暂停/切换 | 隔离 QA 已覆盖 | 真实录制同时回放、声学回声 |
| A-05 自主纪要 | `stableSpeechAutomaticallyProducesStructuredMinutes`、`emptyMeetingsDoNotInventMinutesOrContactTheModel`、`aFocusedQuestionKeepsRelevantConfirmedNotesWithinBudgetAndDisclosesTheReducedContext` | 合成行为已覆盖 | 真实模型语义、延迟和提示频率 |
| A-06 自动问题与回答 | `aMeetingQuestionGetsAnAnswerWithoutManualInput`、`aNewMeetingQuestionGetsAFocusedEvidenceCheckBeforeItsAnswerIsShownReady`、`anAutomaticQuestionCannotHideKnownTimelineFactsFromItsAnswer`、`anAutomaticQuestionCannotMarkAnUnansweredQuestionResolved`、`reopeningAnUnansweredResolvedQuestionDowngradesItsPersistedStatus`、`anAutomaticQuestionWithACitedLaterAnswerMayRemainResolved`、`aFocusedAutomaticQuestionWithoutKnowledgeCitationCannotBeShownReady`、`aFocusedAutomaticQuestionWithAnUnverifiedKnowledgeConclusionCannotBeShownReady` | 合成行为已覆盖 | 真实会议中的 UI 时序与模型质量 |
| A-07 缺失/冲突依据 | `aDocumentQuestionWithoutAKnowledgeCitationCannotBeShownAsReady`、`aFocusedAutomaticQuestionWithoutKnowledgeCitationCannotBeShownReady`、`aFocusedAutomaticQuestionWithAnUnverifiedKnowledgeConclusionCannotBeShownReady`、`aFocusedAutomaticQuestionCannotSelectAnUnprioritizedKnowledgeConflict`、`conflictingKnowledgeSourcesExplicitlyMissingPriorityCannotSelectOneVersion`、`aConflictQuestionRetrievesEvidenceFromEverySelectedDocument`、`aConflictAnswerRetainsEveryRelevantSourceWhenTheModelCitesOnlyOne`、`anAnswerThatAddressesADifferentAmountQuestionCannotBeShownAsReady` | 合成行为已覆盖 | 更多真实问题变体与人工语义复核 |
| A-08 提醒、忽略、降低打扰 | `ignoredAdviceStaysIgnoredAndPauseStillAllowsMinutes`、`markingAFollowUpAsAskedDoesNotResolveIt`、`importantAssistanceKeepsPriorityForPresentationAndPersistence` | 行为已覆盖 | 原生提示频率和完整操作路径 |
| A-09 手动问答 | `aNewManualQuestionCancelsTheOlderAnswerWithoutLosingContext`、`reopeningAnInterruptedManualAnswerOffersRetryWithoutPretendingTheOldRequestIsRunning`；隔离 QA 已验证当前会议与归档详情的手动问答展示及依据入口 | 行为/隔离 UI 已覆盖 | 完整输入、取消/重试操作与真实服务延迟 |
| A-10 知识范围 | `importedKnowledgeCanBeSearchedOnlyWithinTheSelectedScopeAfterRestart`、`aFailedImportIsVisibleAndCanBeRetriedWithoutBeingSearchableEarly`；隔离 QA 已验证资料勾选 | 行为/隔离 UI 已覆盖 | 大规模资料检索与完整导入路径 |
| A-11 说话人关联 | `linkingAMeetingSpeakerUpdatesOnlyThatGroupAndCanBeUndoneAfterRestart`；隔离 QA 已验证会议范围关联/撤销 | 行为/隔离 UI 已覆盖 | 真人语音与真实跨音源身份 |
| A-12 依据与原声核对 | `anEvidenceExcerptHighlightsTheExactSupportingClauseWithContext`、`anEvidenceExcerptFallsBackToTheFullSourceWhenThereIsNoVerbatimMatch`；隔离 QA 已验证当前会议与归档问答/建议沿用同一依据面板 | 行为/隔离 UI 已覆盖 | 文件替换/移除后的全路径复测 |
| A-13 修订保护 | `anEditedMinuteKeepsItsTextUntilTheUserAcceptsAnUpdate`、`changingATaskOwnerAndDueDateKeepsThePreviousFieldsAfterReopening`、`aLateDiskSaveCannotOverwriteANewerUserRevision` | 行为已覆盖 | 原生键盘焦点和更多保存失败路径 |
| A-14 保存、归档、恢复 | `minutesAndUserEditsSurviveReopeningTheLocalArchive`、`interruptedMeetingRecoveryPreservesUntranscribedAudio`、`preparingToQuitStopsCaptureAndSavesARecoverableDraftWithoutWaitingForInference`；隔离 QA 已验证未完成会议提示、恢复记录、待审阅和保存归档入口 | 行为/隔离 UI 已覆盖 | 真实意外退出/断电与完整 UI 路径 |
| A-15 知识收录与删除 | `addingMeetingMinutesToKnowledgeRequiresExplicitlyConfirmedNotes`、`deletingOneMeetingIsRecoverableAndLeavesOtherMeetingsUntouched`、`permanentlyDeletedMeetingAssociationsArePurgedWithoutTouchingOtherMeetings`；隔离 QA 已验证移入回收站确认文案，未执行删除 | 行为/部分隔离 UI 已覆盖 | 用户授权后的完整 UI 删除、恢复和影响复核 |
| A-16 静音、缺失、音源中断 | `silentRecordingDoesNotProduceInventedSpeech`、`aSystemAudioInterruptionIsSavedWhileMicrophoneRecordingContinues`、`anUnavailableOnlineAssistantGivesARecoverableMessage` | 合成行为已覆盖 | 真实音源中断和设备权限 |
| A-17 状态、动效、键盘 | `ContentView`/`SecretaryCompanion` 已接入状态和减少动态效果；最新隔离 QA 已见秘书、准备和详情状态，并验证 Cmd-N 新建会议、Cmd-S 保存归档、Cmd-1/2/3 切换工作区、Cmd-, 打开设置、Tab 进入秘书提问输入框；设置页显示“界面动效/遵循系统设置，使用完整动态效果”；归档详情展示秘书问答、依据和逐段播放入口；默认键盘访问下 Tab 在会议名称与秘书提问框之间循环 | 隔离 UI 已覆盖主要快捷键、动效状态和秘书提问焦点入口 | 完整键盘焦点顺序及实际切换 macOS 减少动态效果开关人工复测 |
| A-18 在线服务设置 | `theSelectedCloudModelUsesItsEndpointAndBearerKey`；隔离 QA 已验证服务/模型设置与本地归档说明 | 行为/隔离 UI 已覆盖 | 真实服务失败降级和发送范围复核 |
| A-19 声纹记忆 | `rememberedVoicesReturnOnlyUnconfirmedCandidatesAndForgettingStopsFutureMatches`、`aSingleRememberedVoiceNeedsHighConfidenceBeforeSuggestingAnIdentity`、`unsuitableVoiceReferencesAreRejectedWithoutSavingAMemory` | 合成行为已覆盖 | 真人声纹阈值与中文质量 |
| A-20 混合分组拆分 | `aMixedSpeakerGroupCanBeSplitBySelectingSpecificUtterances` | 行为已覆盖 | 真实多人重叠片段 |
| A-21 历史检索与导出 | `historySearchFindsSpokenContentWithinTheChosenDates`、`historySearchFindsManualAssistantQuestionsAndAnswers`、`markdownExportPreservesUnresolvedQuestionsAndTaskConfirmation`、`markdownExportPreservesAssistantQuestionsSuggestionsAndStatuses`（含原话与资料依据）、`aLongPDFExportIncludesTheLastUtteranceOnLaterPages`；隔离 QA 通过系统保存面板将 Markdown 与 PDF 写入 `/private/tmp`，并核对实际文件内容和 PDFKit 页数/文本 | 行为/隔离 UI/排版已覆盖 | 完整清理路径和真实资料规模 |
| A-22 录音保留与清理 | `audioRetentionIsOptInAndOnlyCleansExpiredArchivedAudio`；隔离 QA 已验证 7 天设置、启动时到期清理、清理后详情提示、禁用播放按钮和“音频不可用”状态，以及录音清理不可恢复确认文案 | 行为/隔离 UI 已覆盖 | 真实文件系统与用户授权后的删除执行复核 |

## 当前发布判断

- 历史 2026-12-02 基线为 168 项行为回归及 Release 构建；本地模型夹具仅作历史记录，不代表当前在线工作流的验收结果。最新回归结果见开发状态。
- 已覆盖项可以作为 Stage 1 开发完成证据，但不能替代真实麦克风、真实系统音频、真人声纹、长会议性能和真实模型语义验收。
- 第二阶段真实参会不在本矩阵，也不计入第一阶段发布判断。
