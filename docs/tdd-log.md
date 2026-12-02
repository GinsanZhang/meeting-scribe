# TDD 红绿记录

测试边界已经用户确认。以下均先运行红灯，再实现并重跑到绿灯；执行入口为 `sh scripts/swift.sh test --disable-xctest --filter <测试名>`。外部采集与推理使用可控替身，本地文件及音频编码使用真实实现；这些结果不等于真实会议识别质量验收。

| 测试名 | 首次红灯证据 | 随后绿灯验证 |
|---|---|---|
| overlappingMicrophoneAndRemoteSpeechAreBothKept | 公共工作区与发言类型尚不存在，编译失败 | 两个重叠音源均保留 |
| aRevisedUtteranceReplacesItsDraftInsteadOfDuplicatingIt | 同一标识的草稿与修订产生两条记录 | 只保留修订后的发言 |
| delayedRemoteSpeechAppearsAtItsOriginalMeetingTime | 迟到音源按到达顺序排在后面 | 按会议原始时间排序 |
| stoppingAllowsTheTailThenClosesTheMeetingToFurtherSpeech | 缺少收尾状态与停止接口 | 可接收尾段，完成后拒绝新发言 |
| aSavedMeetingCanBeRecoveredByANewArchiveInstance | 缺少本地资料库接口 | 新实例恢复文字与开始时间 |
| utteranceAudioIsRecoveredFromTheCorrectSourceAndTimeRange | 缺少音频存储和片段读取接口 | 重开后按音源与时间读取原始样本 |
| aSpeechSnippetProducesAnAudioFileTheMacPlayerCanRead | 缺少可播放片段接口 | AVAudioFile 正确读取样本、时长与格式 |
| recordingStopsWithBothSourcesTranscribedAndSaved | 缺少录制会话与系统边界 | 停止后两路转录及原音持久化 |
| stoppingCaptureSavesAudioWhileTranscriptionIsStillBusy | 模型被挂起时，后续音源尚未保存，读取返回 nil | 独立保存音频，推理等待不阻塞落盘 |
| continuousSpeechIsWindowedAcrossCapturePackets | 同一句按三个采集包重复输出三次 | 采集包组成窗口后仅输出一次 |
| overlappingRecognitionWindowsDoNotRepeatTheSameSpeech | 重叠窗口重复写入同一句 | 同音源同时间的重复内容去重 |
| cancellingModelPreparationCannotStartCaptureLater | 缺少取消接口与取消状态 | 准备取消后不迟到启动音源 |
| aPartiallyStartedCaptureIsReleasedWhenStartupFails | 启动失败后音源仍运行且状态仍录制中 | 资源释放并保留失败状态 |
| silentRecordingDoesNotProduceInventedSpeech | 静音窗口被替身模型转换成虚构发言 | 静音不生成转录内容 |

日期：2026-11-30。逐项记录为当次聚焦运行结果；后续集成仍需回归和真实环境验证。

## 后续纵向切片（2026-11-30）

| 测试名 | 红灯 | 绿灯 |
|---|---|---|
| invalidSpeechTimesCannotEnterTheMeetingRecord | 缺少非法时间拒绝 | 有限、非负且有效的区间才进入时间线 |
| waveformPeaksComeFromTheSelectedSpeechAudio | 缺少波形接口 | 来自实际源音频样本的峰值 |
| savedMeetingsCanBeFoundByTitleWithNewestFirst | 缺少历史列表 | 名称过滤与时间排序 |
| interruptedMeetingRecoveryPreservesUntranscribedAudio | 缺少恢复操作 | 恢复草稿与未转录尾段音频 |
| reviewedMeetingCanBeArchivedIntoAProject | 缺少归档操作 | 保存归档状态及项目标识 |
| observersSeePreparationRecordingAndFinalReview | 缺少状态订阅 | 准备、录制和收尾状态可观察 |
| waitingForDevicePermissionIsNotShownAsRecording | 等待权限时已显示录制 | 真正启动音源后才进入录制 |
| anUnreadableArchiveDoesNotHideOtherMeetings | 单个 JSON 解码错误使整个列表失败 | 独立计数并保留其他可读会议 |
| stableSpeechAutomaticallyProducesStructuredMinutes | 缺少秘书公共接口 | 无手动提问即可产生结构化纪要 |
| minutesWithoutSupportingSpeechAreRejected | 无效与空来源仍被采用 | 拒绝并给出缺依据说明 |
| anEditedMinuteKeepsItsTextUntilTheUserAcceptsAnUpdate | 缺少修订/采用操作 | 保留人工文本，单条对照采用及历史 |
| aMeetingQuestionGetsAnAnswerWithoutManualInput | 缺少自动问题卡片 | 问题、答案及发言依据关联 |
| ignoredAdviceStaysIgnoredAndPauseStillAllowsMinutes | 缺少忽略/暂停行为 | 重复合并，暂停不影响纪要 |
| emptyMeetingsDoNotInventMinutesOrContactTheModel | 空会议触发模型并产生错误 | 无有效发言不发起整理 |
| lateAutonomousResultsCannotReplaceNewerMeetingContext | 旧异步结果覆盖新上下文 | 请求代次保护 |
| minutesAndUserEditsSurviveReopeningTheLocalArchive | 缺少辅助内容保存/恢复 | 真实磁盘保留人工修订及历史 |
| aNewManualQuestionCancelsTheOlderAnswerWithoutLosingContext | 缺少问答接口 | 新问题生效，旧问题取消且不覆盖 |
| importedKnowledgeCanBeSearchedOnlyWithinTheSelectedScopeAfterRestart | 缺少知识库 | 本地 Markdown/TXT 导入、持久化、范围检索 |
| aTextPDFKeepsThePageNumberForItsEvidence | PDF 导入失败 | 真实 PDF 文本及页码提取 |
| updatingOrRemovingKnowledgeNeverRedirectsAnExistingCitation | 缺少版本/定位/移除 | 旧原文保留，更新及移除有解释状态 |
| aFailedImportIsVisibleAndCanBeRetriedWithoutBeingSearchableEarly | 缺少重试 | 失败不检索，修复后同一资料重试成功 |
| manualAnswersCarryTheSelectedKnowledgeVersionAndExcludeOtherDocuments | 缺少知识问答接线 | 选定范围、版本引用、范围改变后标记过时 |
| autonomousAdviceRetrievesSelectedKnowledgeAndPreservesItsCitation | 自动建议未接知识 | 主动检索、候选答案及资料依据 |
| aRealAssistantAdapterDecodesStructuredOllamaOutputAndKeepsEvidence | 缺少结构化服务适配器 | Ollama 请求与结构化响应（网络替身） |
| theSelectedCloudModelUsesItsEndpointAndBearerKey | 缺少云端端点 | 所选模型、端点和鉴权头（测试专用凭据） |

模型测试使用确定性推理或 HTTP 边界替身，不代表真实模型输出质量。当前本机未检测到运行中的 Ollama 服务。

## 归档、项目与说话人增强

| 测试名 | 红灯 | 绿灯 |
|---|---|---|
| confirmingATaskDoesNotMarkItCompletedOrInventAnOwner | 缺少任务字段与修改操作 | 负责人/期限/确认/完成分别存留 |
| aLateDiskSaveCannotOverwriteANewerUserRevision | 旧保存覆盖人工修订 | 资料库忽略落后的辅助版本 |
| linkingAMeetingSpeakerUpdatesOnlyThatGroupAndCanBeUndoneAfterRestart | 缺少身份目录 | 关联持久化、范围与撤销正确 |
| aMixedSpeakerGroupCanBeSplitBySelectingSpecificUtterances | 缺少指定片段范围 | 只改变所选片段，新片段保留原分组 |
| audioRetentionIsOptInAndOnlyCleansExpiredArchivedAudio | 缺少保留规则与清理 | 默认不清理，仅到期归档音频受影响 |
| deletingOneMeetingIsRecoverableAndLeavesOtherMeetingsUntouched | 缺少回收站 | 恢复原音、记录及其他会议不变 |
| historySearchFindsSpokenContentWithinTheChosenDates | 缺少正文/日期范围 | 只返回范围内的正文匹配 |
| markdownExportPreservesUnresolvedQuestionsAndTaskConfirmation | 缺少导出 | 未决、负责人待确认、未完成及原话保持 |
| aLongPDFExportIncludesTheLastUtteranceOnLaterPages | 缺少 PDF 导出 | 真实 PDF 多页与最后一条发言可提取 |
| projectSelectionSearchesOnlyDocumentsAssignedToThatProject | 缺少项目接口 | 项目持久化及范围检索 |
| addingMeetingMinutesToKnowledgeRequiresExplicitlyConfirmedNotes | 缺少确认及收录 | 只收录主动确认的纪要 |
| twoTasksFromOneUtteranceStaySeparateAcrossAutonomousUpdates | 同一依据的第二任务覆盖第一项 | 两项独立且重复整理不增加 |
| changingAConfirmedMinuteRequiresReviewBeforeItIsConfirmedAgain | 修改后仍保持旧确认 | 修改版本重新待确认 |
| markingAFollowUpAsAskedDoesNotResolveIt | 缺少已问操作 | 已问与已解决分离 |
| disablingMinutesStillAllowsExplicitQuestionsAndLessModeFiltersRoutineSuggestions | 缺少独立开关/优先级 | 关闭纪要仍有自动问题，降低打扰过滤普通建议 |
| turningOffAllAutonomousFeaturesStopsBackgroundModelRequests | 全关闭仍请求模型 | 停止后台自主请求 |
| inPersonSpeakerLabelsStayStableWhenLocalModelClusterNumbersChange | 缺少说话人分析边界 | 编号互换时仍关联同一临时身份 |
| wordTimingSplitsATranscriptWhenTwoPeopleTakeTurnsInsideOneModelSegment | 缺少逐词边界 | 拆分后文字、说话人和原音范围分别对应 |
| rememberedVoicesReturnOnlyUnconfirmedCandidatesAndForgettingStopsFutureMatches | 缺少声纹参考接口 | 重开后推荐仍待确认，忘记后不再使用 |
| unsuitableVoiceReferencesAreRejectedWithoutSavingAMemory | 缺少削波质量边界 | 短、弱、混合及削波参考均拒绝 |
| aSpeakerReferenceRetainsItsModelAndAudioQuality | 缺少录制会话参考读取 | 保留模型标识、有效时长及音量信息 |

上述阶段完整核心回归 60 项通过。SpeakerKit 模型固定公开仓库修订 `556fc52a13327837688f02289457cded017802e9`，避免变更特征空间后复用旧参考；0.85 会内追踪、0.90 跨会议候选及 0.08 分差为初始工程策略，必须用真实模型与标注音频校准，不能当作身份概率或已验收准确率。

## 异常恢复与修订保护（2026-12-01）

| 测试名 | 红灯 | 绿灯 |
|---|---|---|
| aSystemAudioInterruptionIsSavedWhileMicrophoneRecordingContinues | 缺少音源中断事件及保存字段 | 系统音中断区间持久化，麦克风继续保存 |
| retryingAnInterruptedSourceClosesItsSavedGapWithoutStartingANewMeeting | 缺少音源重试接口 | 原会议内恢复并关闭缺失区间 |
| correctingTheOriginalSpeechMarksItsConfirmedMinuteForReview | 缺少来源文本快照与复核标记；原确认仍有效 | 原话修正后需要复核且取消旧确认 |
| anEarlierAssistantDraftLoadsWithoutLosingItsUserRevision | 缺少 revision 等新增字段导致解码失败 | 兼容早期草稿，保留内容和人工修订 |
| aFailedDirectoryWriteDoesNotLeaveAnUnsavedContactInMemory | 写盘失败后内存仍出现新联系人 | 失败回到已保存目录状态 |
| inputMetersShowBothRealSourceLevelsAndReturnToZeroAfterCaptureStops | 缺少电平订阅 | 双音源真实 RMS 与停止归零 |
| anUnavailableLocalAssistantGivesARecoverableMessage | 原始网络错误未说明恢复操作 | 本地 Ollama 不可用时提示继续记录及恢复方式 |
| reopeningAProjectMeetingPreservesItsDocumentOnlyReferenceScope | 缺少整体重开接口；原生页面混用归档项目与参考项目 | 记录与辅助整体读取，原生保持单文档参考范围 |
| aFailedTranscriptionRangeSurvivesReopeningWhileLaterSpeechAndOriginalAudioAreSaved | 缺少 processingIssues | 转录失败区间、原因、音源持久化，后续转录和失败段原音保留 |
| anAnswerFinishingAfterItsKnowledgeWasReplacedIsMarkedStale | 文档更新期间的迟到答案仍为 ready | 答案标记过时，保留当时版本供核对 |
| autonomousOutputFromRemovedKnowledgeCannotBecomeCurrentMinutes | 已移除资料的迟到模型结果仍生成当前纪要 | 丢弃过时整理结果并提示重新整理 |
| aFailedKnowledgeRemovalLeavesTheSavedDocumentSearchable | 写盘失败后内存将资料视为移除 | 回滚状态，原资料仍可见和检索 |
| aKnowledgeImportThatCannotSaveItsInitialStateDoesNotAppearAsProcessing | 初始保存失败仍留下处理中条目 | 失败不留下未保存条目 |
| reconfirmingARestoredTaskPinsTheReviewedSpeechWithoutCompletingTheTask | 缺少重开时原话上下文；待办确认不清除复核标记 | 重开后重新确认绑定当前原话，未自动完成 |
| changingATaskOwnerAndDueDateKeepsThePreviousFieldsAfterReopening | 缺少字段修订历史 | 真实保存/重开保留原负责人、期限、来源及完成状态 |
| anUnexpectedCaptureFailureLeavesAWarningInTheReopenedMeeting | 采集流异常只保留临时错误，重开无警告 | 重开仍说明提前中止，已保存转录和原音可访问 |
| aPDFPageDoesNotStartWithTheTailOfAShortUtterance | 第 3 页以“题。”两字开始 | 短发言整段换页，长段仍可跨页前进 |
| meetingTimestampsUseTheAudioCaptureOrigin | 会议起点取开始返回后的墙上时间 | 记录及重开采用音频采集起点，等待权限仍不显示录制 |
| anInterruptedKnowledgeImportBecomesRetryableAfterRestart | 中断的 processing 条目重开后仍处理中且无法重试 | 转为可解释的失败状态，同标识重新导入成功 |
| updatingKnowledgeMarksExistingAnswersAndAdviceStaleWithoutChangingTheirCitations | 缺少已有结果刷新接口 | 资料更新使已有答案/建议过时，原版本引用不变 |
| aCorrectedSourceCannotSilentlyReplaceAPreviouslyConfirmedMinute | 取消旧确认后，模型直接覆盖原已确认文本 | 保留原文本，显示单条新建议及需要复核状态 |

另增强 `anEditedMinuteKeepsItsTextUntilTheUserAcceptsAnUpdate`：采用后仍被旧来源快照标为需要复核（红），现已绑定当前来源并清除已处理的复核标记（绿）；采用时缺少完整旧版本来源历史（红），现保留采用前文本、来源标识及当时原话（绿）。

该阶段完整核心回归 81 项通过；原生采集、实际模型质量及完整验收仍独立验证。Keychain 使用隔离的合成凭据完成真实保存/替换/读取/删除；不输出凭据值、不使用产品密钥。合成四页 PDF 已逐页检查中文、页边界与页码。

## 真实模型边界回归（不计入上述 81 项）

`scripts/run-speech-benchmark.sh <fixture-v2.caf> --require-chinese` 在实际 Whisper base 上先因英文输出及模型控制标记返回失败（红）。核对当前 SDK 默认值后，生产适配器明确启用语言检测、跳过控制标记并使用转录任务；同音频再次执行输出中文且无控制标记（绿）。但人工内容核对仍有日期错误、错字和重复尾句，整体质量不通过；结果与限制见 [执行验证记录](validation-results.md)。不把有限格式回归当作完整识别验收。

## 识别上下文、原话修订与范围传递

| 测试名 | 红灯 | 绿灯 |
|---|---|---|
| longerAudioContextRevisesEarlierSpeechWithoutChangingItsIdentityOrRepeatingIt | 后续识别仍缺前文，未修正日期并出现重复 | 扩展上下文、按时间修订同一标识，后续原音仍正确 |
| contextReflowKeepsReplacedSpeechAsEvidenceWithoutLeavingDuplicateActiveRows | 缺少历史原话查询；真实模型合并后残留旧行 | 当前列表替换旧片段，旧版本及其原声可重开查询 |
| revisedSpeechAudioDoesNotOverwriteAnEarlierPlayableRevision | 相同标识的新范围覆盖旧 CAF 文件 | 旧、新播放文件互不覆盖，时长分别正确 |
| aReplacedSpeechCitationRetainsItsAssociatedSpeakerAndSupportsUndo | 被替换的原话未解析已关联身份 | 当前与历史原话均按关联解析，撤销同样有效 |
| revisingMeetingSpeechMarksExistingAnswersAndAdviceStale | 原话已改但已有回答仍 ready | 自动卡片与手动回答保留生成时原话并标过时 |
| exportingAMinuteAfterSpeechReflowKeepsItsOriginalEvidenceAndOwner | 导出丢失旧原话和负责人 | 保留当时原话、原负责人及复核说明，旧确认不冒充当前确认 |
| aConfirmedMinuteWhoseSourceChangedCannotEnterKnowledgeAsCurrent | 旧确认在来源修正后仍被收录 | 收录前再次核对当前来源，拒绝尚未复核内容 |
| rollingContextPreservesWordsAtItsLeftEdgeWithoutRepeatingTheEarlierSpeech | 上下文移动后重复前文词语 | 按字词时间保留跨边界原段，36 个标注词各保留一次 |
| anAnswerThatFinishesAfterItsMeetingSourceWasCorrectedIsStale | 生成期间原话被改，迟到回答仍 ready | 回答标过时，保留当时原话 |
| reopeningAssistanceAgainstRevisedSpeechRequiresReviewBeforeItIsShownAsCurrent | 重开后的旧确认/答案仍显示当前有效 | 不调用模型即可核对来源并标记复核/过时 |
| speechClipsPreferClauseBoundariesInsteadOfSplittingAQuestionLeadIn | “是否”被分在上一段，“提前发布”在下一段 | 按停顿、语气标点和可读长度组合语音，不拆该问题引导词 |
| removingReferenceScopeDoesNotResendAnOldCitedDocumentThroughCachedAdvice | 实际待发送 JSON 在 knowledge=[] 时仍携带旧卡片的资料原文 | 新请求排除过时/不在当前检索来源中的历史卡片；历史引用仍保留在本机 |

当前完整核心回归 93 项通过。新增的全局回听控制、修订范围缓存、失效音频重试与引用界面已编译；这些新 UI 路径尚未重新执行原生验收。

## 保存、恢复与真实问答故障回归

| 测试名 | 红灯 | 绿灯 |
|---|---|---|
| aLateWorkspaceSaveCannotUndoArchivingOrAudioCleanup | 迟到的工作区快照重新打开已归档状态或恢复录音标记 | 记录携带修订号，磁盘拒绝低版本写入 |
| aFailedSaveRemainsUnsavedAndCanBeRetriedWithoutLosingRecognizedSpeech | 元数据写盘失败被误归为转录故障，缺少未保存状态和重试 | 已识别文字留在内存，保存失败可观察；恢复目录后重试并重开成功 |
| askingAboutAReplacedSpeechClipKeepsItsOriginalWordsAndMarksTheAnswerForReview | 选中旧引用后请求丢失原话，回答来源被丢弃 | 传递历史原话与复核标记，保留引用，回答标为待复核 |
| recoveryShowsTheUntranscribedTailOfEachSourceAsAPlayableSavedIssue | 草稿恢复后原音尾段存在但界面没有可见入口 | 按音源保存待转录区间，重开不重复，实际 CAF 可读且时长正确 |
| anUnsupportedQuestionPreservesTheSpecificMissingInformationWithoutInventingCitations | 无来源的依据不足说明被通用文案覆盖 | 保留具体缺失信息，不虚构引用，确定答案仍需有效来源 |
| aManualAnswerIsUsableWhenUnrequestedAutonomousFieldsHaveInvalidShapes | 真实模型返回有效 answer，但多余自动建议结构错误导致整个手动回答失败 | 手动模式只解码 answer，继续校验其引用；不采用多余自动内容 |

当前完整核心回归 99 项通过。真实 Qwen2.5:7b 合成用例曾复现手动问题被错误生成为自动卡片、待办负责人/期限遗漏、无关字段破坏有效回答。前两轮改动仅追加路由指令，未解决手动问题；后改为独立手动问答指令，资料问答和冲突说明恢复，余下字段/解析问题继续同组复测。实际结果另记于 validation-results.md，不将模型替身绿灯当作真实语义质量通过。

| 后续测试 | 红灯 | 绿灯 |
|---|---|---|
| aRecognitionBacklogCatchesUpWithoutRepeatedlyProcessingEveryOldContextWindow | 120 秒已落盘音频在首轮模型阻塞后仍请求 24 次、重复处理 649 秒上下文 | 合并尚未处理的范围，单次不超过 30 秒、请求至多 7 次且总输入至多 180 秒；全部 120 个标注词各出现一次，完整原音仍可读取 |
| anInferredYearCannotBecomeATaskDeadlineWhenTheOriginalSpeechOnlyGivesAMonthAndDay | 实际模型补写的 2023 年进入待办期限 | 模型期限须为支持发言中的原文，否则保留待确认；任务、负责人和原话依据不丢失 |

另增强已有 HTTP 边界用例：Ollama 未设置随机性（红），现显式使用 temperature=0.2，与云端适配器一致（绿）。完整核心回归 101 项通过。积压用例检验算法工作量与不漏词，不替代实际模型的长会速度验收。

## 退出保护、实时问题队列与恢复

| 测试名 | 红灯 | 绿灯 |
|---|---|---|
| preparingToQuitStopsCaptureAndSavesARecoverableDraftWithoutWaitingForInference | 缺少不等待推理的退出保存入口 | 模型挂起时仍停止采集并落盘 finishing 草稿；重开恢复六秒原音与待转录区间 |
| longEditingHistoryStaysInTheArchiveWithoutInflatingTheNextModelRequest | 81 次修订历史进入请求，请求约 198 KB | 仅发送当前纪要及状态，请求小于 30 KB；磁盘仍保留全部 81 次修订及当前人工文本 |
| anExplicitMeetingQuestionIsVisibleAsPreparingBeforeItsCandidateAnswerArrives | 无 preparing 状态，只有整批推理结束后才有问题卡片 | 明确问题先进入准备队列，答案更新同一卡片，不制造手动对话 |
| aMeetingQuestionAutomaticallyGetsAFocusedAnswerWhenTheGeneralSummaryMissesIt | 通用整理遗漏问题后没有答案 | 自动发起针对该问题的准备，保留触发原话、条款引用及缺口状态；相同上下文不重复准备 |
| merelyRepeatingAMeetingQuestionIsNotShownAsAReadyCandidateAnswer | 复述问题被标为 ready | 不能作为完成的答案，继续专门准备有依据的回答 |
| liveAssistantObserversReceiveThePreparingQuestionBeforeInferenceCompletes | 缺少实时状态订阅接口 | 订阅者先收到准备状态，推理后收到完成状态与更高修订号 |
| reopeningAnInterruptedAutonomousQuestionShowsRetryInsteadOfEndlessPreparation | 重开后仍 preparing | 变为可重新准备的失败状态，保留原话与标识 |
| retryingAFailedMeetingQuestionUpdatesThatCardWithoutStartingAManualConversationOrRepeatingTheSummary | 缺少单条自动问题重试入口 | 只重试该问题，保持卡片标识，不重跑整篇纪要、不产生人工聊天记录 |
| clearSpokenQuestionsDoNotDependOnTheRecognizerChoosingAQuestionMark | 中文“吗。”及英文“Can we ... .”未进入问题队列 | 明确语法问题可识别，普通陈述不进入该队列 |
| reopeningAnInterruptedManualAnswerOffersRetryWithoutPretendingTheOldRequestIsRunning | 重开后人工问答永久 preparing、正文为空 | 保留原问题，说明上次未完成并可重新提问 |
| anInventedYearInTheMinuteTextIsRejectedWhileOtherGroundedMinutesRemain | 期限字段虽被拒绝，正文中补写的 2023 年仍被采用并进入后续请求 | 拒绝支持原话没有的年份，其他有依据纪要保留；原话明确给出汉字年份时可接受相应数字年份 |

完整核心回归 112 项通过，Release 构建通过。年份保护当前覆盖中文“年”及数字日期写法，不代表任意语言、任意数字事实均已验证。退出代理、未提交编辑提示、进行中写入等待、实时状态订阅、单条重试和角色动效已接线；本轮桌面接口无法取得正式及测试窗口，新增原生路径尚未完成验收，已向用户询问锁屏状态。


## 期限引用、聚焦核对与录制配置（2026-12-01，113–120）

| 测试名 | 红灯 | 绿灯 |
|---|---|---|
| aQuotedDeadlineKeepsTheOriginalWordsAndItsSupportingSpeechWhenSaved | 新引用对象无法解码，纪要未采用 | 原文期限、对应发言及负责人正确，真实磁盘重开不变 |
| aDeadlineQuoteCannotClaimAnUnrelatedSpeechAsItsSource | 期限指向无关发言仍被采用 | 无效期限舍弃，保留可核对纪要 |
| anExplicitCommitmentMissedByGeneralAssistanceGetsOneFocusedMinutesPass | 明确承诺没有待办 | 最多补查一次，保留负责人和原话期限 |
| aFailedMinutesSupplementKeepsTheAlreadyPreparedNotesAndReportsTheGap | 补查超时丢失首轮有效纪要 | 保留首轮结果并提示补查未完成 |
| anIncompleteCommitmentIsSupplementedWithoutAddingADuplicateTask | 已有待办期限为空且未补查 | 补全字段，同一来源单个待办不重复 |
| aQuestionAloneDoesNotBecomeACommittedTaskOrDecision | 单独提问生成了待办与决定 | 保留未决问题，拒绝无确定事实支持的待办/决定 |
| aNewMeetingQuestionGetsAFocusedEvidenceCheckBeforeItsAnswerIsShownReady | 新问题直接展示综合整理中的未核对 ready 答案 | 进入独立核对，采用候选答案与相应状态，不新增手动对话 |
| reopeningAMeetingKeepsTheRecordingSettingsUsedForThatSession | 缺少配置快照及录制接口 | 录制选项保存在该会议，真实目录重开可读取 |

完整核心回归 120 项通过。待办补查仅覆盖可识别的明确承诺提示词，最多一次；它不保证模型一定提取成功。独立问题核对不等于事实已自动证明；实际模型仍有已记录的未知/否定混淆。录制配置快照不包含密钥或设备 UID；辅助模型逐请求使用记录仍待补齐。


## 长段资料、字段合并与忽略后的打扰（121–123）

| 测试名 | 红灯 | 绿灯 |
|---|---|---|
| aLongUnbrokenParagraphIsRetrievedAsBoundedOriginalEvidenceIncludingItsEnd | 单段资料整体进入检索结果，超过约束 | 新导入长段按不超过 1000 字、120 字重叠分片；首尾事实仍可检索，段落/版本及原文解析正确 |
| aDeadlineSupplementIsKeptEvenWhenTheTaskWordingDoesNotChange | 文案相同使新增期限被去重丢弃 | 去重同时比较负责人和期限，单项字段更新得到保留 |
| dismissedAdviceCannotReturnWithNewWordingUntilItsSupportingContextChanges | 重开后同一背景的建议换标题重新出现 | 同类同发言/资料依据的已忽略内容不重提；原话变化后可提示新背景 |

完整核心回归 123 项通过。既有长段目录与已确认纪要收录的分片迁移、全部请求预算仍待补齐，不把新导入分片当成全面上下文控制。


## 原生麦克风回调崩溃（不增加核心测试计数）

用户报告正式版在 AVFAudio 音频 tap 的后台回调中触发 Swift executor 检查。核心替身不会执行该 OS 回调，未据 123 项核心通过宣称覆盖此问题。用实际 AVAudioEngine 软件源及离线 render 在 RealtimeMessenger 队列复现相同 SIGTRAP 后，仅将 tap 闭包显式标为 @Sendable，再运行同一软件源得到多次音频帧且正常退出；生产 installTap 同样修正。详见 [原生回调诊断与边界](validation/microphone-callback-crash.md)。真实输入设备仍待授权后复测。


## 长会议上下文与处理检查点（124–131）

| 测试名 | 红灯 | 绿灯 |
|---|---|---|
| anOlderLongPassageCanBeSearchedInSmallPiecesWithoutChangingItsExistingCitation | 旧目录返回12011字整段 | 补索引为短片段，原引用全文/页码/段落及版本不改；二次重开ID稳定 |
| aLongConfirmedMinuteIsSearchableAsBoundedEvidenceImmediatelyAfterCollection | 收录后立即检索返回4211字整段 | 确认纪要收录也分片，末尾事实及来源会议保持 |
| oldPinnedEvidenceIsNotResentInsideCachedAdviceButRemainsAvailableForReview | 缓存建议把超出当前输入的旧原话全文再次发送 | 只发送卡片当前字段及引用标识，原始依据在本机保存、重开可核对 |
| aLongMeetingIsProcessedInBoundedRequestsWithoutDroppingItsEarlierFacts | 100条仅处理最后80条，单次消息及HTTP体过大 | 分批处理所有100条；该用例每次消息内容≤14000 UTF-8字节，含schema的HTTP体≤40000字节 |
| aPartialLongMeetingResultSurvivesALaterRequestFailure | 后续批次超时使首批已得纪要全部丢失 | 保留已得结果并报告未完成；后续扩展验证故障修复/真实目录重开后补完24条，已完成发言未重复提交 |
| aFocusedQuestionKeepsRelevantConfirmedNotesWithinBudgetAndDisclosesTheReducedContext | 320条既有纪要使消息内容197764字节、请求228808字节，无范围说明 | 请求受预算控制，保留相关已确认条目及选中原话；原条目不删改，回答保存本轮只用部分上下文的说明 |
| reducedAutonomousContextRemainsVisibleAfterTheMeetingIsReopened | 自动整理的范围说明未保存 | 中性说明随自动结果保存，重开保留；不冒充错误，也不冒充使用完整上下文 |
| aNewSpeechAfterRestartDoesNotResubmitTheWholeAlreadyProcessedMeeting | 新增1条时重复请求整场60条 | 已处理原文检查点持久化，仅补新增/修订；手动重新整理显式强制刷新 |

截至该批次完整131项通过。消息预算包含系统指令及JSON；Ollama明确请求16K上下文并保留最多2048输出token。预算是输入控制，不是推理正确性或实时性承诺；不能据测试用例的HTTP体大小宣称任意设置输入都已逐项验证。


## 短问题与实际模型范围（132–133）

| 测试名 | 红灯 | 绿灯 |
|---|---|---|
| aShortExplicitQuestionStillGetsAnAutomaticCandidateWithoutManualInput | “为什么？”与“Why?”被6字门槛漏掉，未出现问题卡片 | 最短2字，短明确问题也自动准备候选/缺口，不增加手动对话 |
| omittedStaleAdviceDoesNotInflateTheRequestOrRemainAnEditableSchemaTarget | 1500条过时卡片正文未发，却把UUID全部放入schema，HTTP体64746字节 | 输入与schema使用同一筛选范围，未提供卡片不能成为可修改目标；本机历史1500条仍保留 |

最新完整核心136项通过，Release复核通过（本轮独立包构建成功）。上述仍不是实际麦克风、回声或模型语义质量通过。

## 会话设置留档（本轮）

| reopeningAMeetingKeepsTheRecordingSettingsUsedForThatSession | 会议记录只保留转录与声纹配置，重开后无法核对当次辅助回答使用的服务和模型 | 启动会话时把辅助 provider/model 与转录、音源、声纹设置一起快照；旧记录缺少新字段时仍可读取 |

新增行为测试通过；本次单项运行同时完成 Release 目标的增量编译。该快照只记录服务名和模型名，不记录云端密钥、设备标识或原始音频。

随后新增 `anAnswerThatAddressesADifferentAmountQuestionCannotBeShownAsReady`：当模型对费用/金额问题返回日期等无关的 ready 文本时，安全护栏降为依据不足并提示补充报价或计费条款；`conflictingEvidenceWithoutAnExplicitPriorityCannotSelectOneVersion`：冲突资料没有优先级时，不允许把某一版本写成应执行版本；`anOlderMeetingWithoutAssistantSettingsStillOpens`：新增设置字段不阻断旧会议归档。完整回归为 136 项通过。

## 继续补齐 P1 归档、依据与准备状态

| 测试名 | 红灯 | 绿灯 |
|---|---|---|
| permanentlyDeletingATrashedMeetingRemovesItsAssetsAndLeavesOtherMeetingsUntouched | 回收站只有可恢复删除，缺少永久删除接口 | 永久删除仅作用于已移入回收站的目录，删除其录音、辅助状态和记录，不影响其他会议；回收站提供二次确认 |
| anEvidenceExcerptHighlightsTheExactSupportingClauseWithContext | 依据面板只显示整段资料，无法区分支持片段 | 逐字匹配时突出支持片段；无法逐字匹配时保留完整原文并明确提示核对，不把解读伪装成引用 |
| anEvidenceExcerptFallsBackToTheFullSourceWhenThereIsNoVerbatimMatch | 无逐字匹配时缺少安全回退规则 | 完整原文可见，`isExactMatch` 为 false |
| preparationReportsTheModelCheckpointBeforeAudioSourcesAreStarted | 准备状态只有统一的“准备模型和音源” | 在启动录音前可观察转录模型阶段，成功后进入音源阶段并最终就绪；取消/失败分别留有状态 |

该增量后完整核心回归为 **140 项通过**；Release 及真实设备、回声、真实模型语义和完整原生验收仍不能由这些核心测试代替。

## 原生回声抑制准备

在 `NativeAudioCapture` 启动麦克风引擎前调用 Apple `setVoiceProcessingEnabled(true)`；输入设备不支持时降级为普通录音，不把编译或替身测试误称为声学回声通过。当前核心回归为 **142 项**，需在真实扬声器/耳机、录制中回放和不同系统输入设备上实测 A-04。

## 资料引用完整性护栏

| 测试名 | 红灯 | 绿灯 |
|---|---|---|
| aDocumentQuestionWithoutAKnowledgeCitationCannotBeShownAsReady | 明确要求资料/条款依据的问题，即使答案没有 `passageIDs` 也显示 ready | 资料检索有结果但答案没有引用时降为依据不足，并给出可重试/补充依据提示 |
| autonomousAdviceThatUsesDocumentsMustCarryTheirCitation | 自动问题卡片使用资料内容却不携带资料引用，仍显示 ready | 问题或其原话明确涉及资料/条款且未返回引用时，自动卡片降为依据不足 |

该增量后完整核心回归为 **142 项通过**；真实 Qwen 语义、真实设备和完整原生路径仍需独立复核。

## A17 减少动态与键盘路径补强

原生界面中，秘书角色、片段波形/进度和转录自动跟随现在读取系统 `accessibilityReduceMotion`；启用后不启动时间线动画，也不使用滚动过渡动画。录制中的停止和审阅后的保存归档统一提供 Cmd-S 快捷键。该项通过 Debug 构建与重复全量核心回归，仍需在隔离原生窗口中验证焦点顺序及键盘路径。

## 模型缺失时的准备失败文案（143）

| 测试名 | 红灯 | 绿灯 |
|---|---|---|
| aMissingTranscriptionModelProducesAnActionableSavedFailure | WhisperKit 的 `Model not found` 与取消尾部原样写入失败记录，用户无法判断如何恢复 | 失败记录、准备状态和当前提示统一为中文可操作说明；旧记录在界面展示时也转换为同一说明，保留可重试路径 |

完整核心回归增至 **143 项**。本轮 Release 构建与签名通过；真实模型文件存在性、实际设备权限和录音仍需原生环境复测。

## 助手输出安全护栏与限定真实模型复测（144–147）

| 测试名 | 红灯 | 绿灯 |
|---|---|---|
| `assistantResponseSchemaCapsGeneratedTextWithoutChangingReferenceBoundaries` | 结构化输出只限制字段类型，模型可用重复文本耗尽响应并破坏后续解析 | 为纪要、问题、建议、回答和引用原话设置长度上限；引用标识边界保持不变 |
| `anAutomaticKnowledgeQuestionWithAnUnverifiedConclusionCannotBeShownReady` | 自动问题引用资料但把未核对结论直接标为 ready | 结论缺少前提或证据时降为依据不足，并保留候选解读 |
| `conflictingKnowledgeSourcesExplicitlyMissingPriorityCannotSelectOneVersion` | 冲突资料同时提到优先级但明确“未注明优先级”时仍选择执行版本 | 明确缺少优先级时不选定版本，要求补充确认 |
| `anUnresolvedGroundedAnswerCarriesKnownTimelineFactsAndIsNotShownReady` | 手动回答遗漏已知日期或把未确认前提写成确定答案 | 回答降为依据不足，并携带可核对的时间线原话 |

本轮核心回归为 **147 项通过**。使用隔离端口 `127.0.0.1:19144` 的真实 `qwen2.5:7b` 对固定合成会议与 TXT 资料执行限定检查，自动待办/日期、资料不足降级、时间线事实、费用证据缺失和冲突优先级护栏均通过；结果目录为 `/private/tmp/meeting-scribe-assistant-check/7D135DFC-F65F-468B-A0DC-A9885B49141E`。该检查不读取正式会议、不启用麦克风，且脚本明确保留人工复核要求，不能替代完整语义、延迟、真实音频或 A01–A22 验收。

## 隔离原生设置验收补充

隔离 QA 包 `com.meeting-scribe.qa.menufix` 的设置页验证了 A-22 的用户入口部分：自动清理默认为关闭；切换为“归档后保留 7 天”后关闭并重新打开设置，仍显示 7 天。页面同时说明不会清理进行中的会议、纪要或知识资料。该轮不启动真实采集；文件级到期清理继续由核心测试覆盖，不能替代完整 A-22。

## 回收站删除入口 UI 修复

隔离原生 QA 发现回收站列表中的“彻底删除”按钮未呈现。将恢复与永久删除改为显式边框按钮、扩展列表行布局并补充带会议标题的辅助功能名称；重新构建的 Release 包显示两个按钮，永久删除可打开二次确认且本轮已取消。核心回归保持 **147 项通过**。

## 永久删除会议时清理身份关联

| 测试名 | 红灯 | 绿灯 |
|---|---|---|
| permanentlyDeletedMeetingAssociationsArePurgedWithoutTouchingOtherMeetings | 会议文件被永久删除后，独立的说话人关联仍留在 `speakers.json`，未来重建同一会议 ID 可能错误恢复身份 | `SpeakerDirectory.removeAssociations(for:)` 只清理目标会议的关联；其他会议关联和记住的声纹保持，重开目录后边界仍成立 |

实现将永久删除流程接到会议会话层：回收站资产删除成功后再清理该会议身份关联；移入回收站或恢复不会提前丢失可撤销关联。单项测试先红后绿，随后完整回归验证。

## 回收站后的助手生命周期清理

| 测试名 | 红灯 | 绿灯 |
|---|---|---|
| aLateAssistantWriteCannotRecreateATrashedMeeting | 迟到的助手保存缺少归档边界验证，可能在会议移入回收站后重新创建活动目录文件 | 归档层拒绝对已移入回收站的会议写入，回收站内原助手状态仍保留；会话层同时取消观察/重试任务并清除内存投影 |

移入回收站前先停止可能并发写入的助手任务，资产移动成功后清理缓存；永久删除复用同一缓存清理。完整核心回归增至 **149 项通过**。

## 重要提醒优先级持久化与展示

| 测试名 | 红灯 | 绿灯 |
|---|---|---|
| importantAssistanceKeepsPriorityForPresentationAndPersistence | 模型返回的 `priority=important` 只用于过滤，卡片状态没有该字段，保存/重开后丢失 | `AssistanceCard` 保存优先级并兼容旧归档；重要卡片可在 UI 中排序和标识，JSON 重开仍保持重要状态 |

本轮先以状态持久化测试锁定红灯，再补模型字段、旧数据解码兼容和面板呈现；完整核心回归增至 **150 项通过**。

## 实时纪要更新时间提示

`AssistantState.updatedAt` 原本会保存，但实时纪要标题只显示“正在整理”，整理完成后用户无法知道最近更新时间。界面现在在非整理状态显示本地化的“更新于 HH:mm”并提供完整辅助功能名称；减少动态效果时仍保留该静态信息。既有 `updatedAt` 持久化测试和 **150 项**核心回归保持通过，Release 构建通过。

## 回收站损坏条目容错（151）

| 测试名 | 红灯 | 绿灯 |
|---|---|---|
| `anUnreadableTrashEntryDoesNotHideOtherRecoverableMeetings` | 回收站目录中一条损坏记录会让整体读取失败，其他会议无法恢复 | `listTrash()` 逐条读取，返回可读会议与不可读数量；会话层保留可恢复列表并提示异常，原文件不被改写 |

本轮完成红→绿后，完整核心回归为 **151/151**；Release 构建及真实设备、真实模型和 A01–A22 全量验收仍需独立复核。

## 回收站异常提示 UI 红→绿

- 红：独立 QA 注入不完整回收站目录后，提示先显示为字面量 `(trash.unreadableCount)`，且回收站 sheet 没有就近提示。
- 绿：修正字符串插值，并在回收站 sheet 内显示实际不可读数量、保留可恢复列表和“关闭提示”按钮；独立包 `com.meeting-scribe.qa.warning` 复测显示“回收站有 1 条记录”。
- 修正后完整核心回归仍为 **151/151**，Release QA 包构建并签名通过。

## 历史检索覆盖会中问答（155）

| 测试名 | 红灯 | 绿灯 |
|---|---|---|
| `historySearchFindsManualAssistantQuestionsAndAnswers` | 历史检索只检查标题、转录和自动纪要；用户在会中向秘书提过的问题及回答无法被搜到 | `MeetingArchive.list(query:)` 同时检查自动建议、手动问答的问题和回答正文；原有标题、转录、纪要和日期过滤保持不变 |

本轮按红→绿完成；完整核心回归增至 **155/155**。搜索仍只返回会议记录，不改变问答、引用或纪要内容。

## 导出保留秘书问答与建议状态（156）

| 测试名 | 红灯 | 绿灯 |
|---|---|---|
| `markdownExportPreservesAssistantQuestionsSuggestionsAndStatuses` | Markdown 导出只包含纪要和逐字稿，会中问答、建议追问及其“依据不足/已就绪”等状态会丢失 | 新增“秘书问答与建议”章节，导出手动问答、自动建议、处理状态、已忽略/已问标记，以及关联的原话和资料依据；空状态仍显示“暂无记录” |

本轮按红→绿完成；完整核心回归保持 **156/156**。PDF 复用同一 Markdown 内容，因此同步保留问答、状态和依据；原始音频和引用定位规则不变。

## 归档详情回顾秘书问答与建议

- 归档会议详情原先只展示纪要和逐字稿，用户重新打开会议时看不到会中问答与建议追问。
- 新增只读 `ArchivedAssistantSummary`，展示会中问答、自动建议、处理状态、已忽略/已问标记和参考范围说明；不会在打开历史会议时重新触发模型请求。
- 历史搜索输入提示同步说明可搜索秘书问答；SwiftUI 编译与完整 **156/156** 核心回归通过。
- 归档问答和建议补充“依据”入口，复用原话/资料引用面板；打开面板只读核对，不会启动新的模型请求。带问答的隔离会议已复测：面板展示知识原文、会议原话、时间戳、说话人及播放入口；完整 **156/156** 核心回归通过。
- 隔离夹具脚本新增 `--add-manual-exchange`，可为既有合成归档记录补充带原话和资料引用的手动问答；重启 QA 应用后已确认“会中问答、会议问题、建议追问”三类历史内容同时展示，手动问答也能打开依据面板。

## 导出失败反馈（157）

| 测试名 | 红灯 | 绿灯 |
|---|---|---|
| `exportToAnUnavailableDestinationFailsWithoutReportingSuccess` | 导出目标目录不可用时缺少边界回归，容易把未写入误认为成功 | `MeetingExporter` 对不可写目标抛出错误且不创建半成品；归档界面将失败转换为明确错误对话框，提示检查位置后重试 |

本轮按红→绿完成；核心回归增至 **157/157**，Release 构建与签名通过。

## 动效状态与键盘焦点提示

- 设置页新增“界面动效”状态说明，明确小秘书、波形进度和转录自动跟随遵循 macOS 的“减少动态效果”设置；关闭动画后仍保留文字和按钮反馈。
- 隔离 QA 复测确认 Tab 可进入秘书提问输入框；Cmd-N/Cmd-S 的既有快捷键继续生效。完整焦点顺序和实际系统动效开关仍属于人工验收项。
- SwiftUI 编译、Release 签名和完整 **157/157** 核心回归通过。

## 未完成会议恢复入口隔离验收

- 隔离夹具脚本新增 `--add-recovery-fixture`，生成带一段合成录音的未完成会议；历史详情显示“这场会议尚未正常结束，可恢复已保存的内容”。
- 点击“恢复记录”后，界面进入待审阅状态，保留逐字稿与逐段回听，并显示“保存归档”；未启动真实录音或修改正式数据。

## 归档 Markdown 导出原生路径

- 隔离 QA 通过“更多 → 导出 Markdown”打开系统保存面板，使用“前往文件夹”选择 `/private/tmp`，写入 `meeting-scribe-qa-export.md` 后显示“已导出”。
- shell 核对文件真实存在，内容包含会议标题、四类纪要章节、秘书问答章节和逐字稿；本次记录无纪要/问答时正确显示“暂无记录”。
- 未操作正式会议目录；PDF 的系统保存面板和录音清理仍待单独复测。
- 随后通过同一保存面板导出 PDF 到 `/private/tmp/meeting-scribe-qa-export.pdf`；PDFInfo 显示 1 页 A4，PDFKit 读取到标题、章节和 `[00:00]` 逐字稿，系统“已导出”提示与真实文件结果一致。

## 录音清理后的历史详情状态

- 隔离夹具脚本新增 `--add-cleaned-audio-fixture`，创建文字保留、音频已移除的归档记录。
- 原生 QA 复测确认详情显示“录音已清理，文字和纪要仍保留”，片段播放按钮 disabled，并显示“音频不可用”；不会伪装成可播放状态。
- 真实保留周期到期和用户确认删除仍需单独验收。

## 归档录音到期自动清理隔离验收

- 隔离夹具脚本新增 `--add-expired-audio-fixture`，生成 31 天前结束的归档会议，并将隔离保留规则设为 7 天。
- 重启 QA 后，`loadDataManagement()` 自动清理到期录音；历史详情保留逐字稿、禁用播放并显示“音频不可用”，设置页仍显示“归档后保留 7 天”。
- 未操作正式会议目录；用户主动删除确认路径仍需单独验收。

## 删除确认文案隔离验收

- 选中仍有合成录音的归档会议，打开“删除这场会议的录音…”后确认对话框明确写出：录音与回听缓存不可恢复，文字、纪要和知识资料仍保留；点击取消后录音继续可用。
- 打开“移入会议回收站…”后确认对话框明确写出：录音、转录和纪要可恢复，主动收录的知识资料独立保留；点击取消后会议仍在历史列表。
- 未执行删除；真实删除、恢复和永久删除需在获得用户授权后单独验收。

## 金额问题相关性与引用前提完整性护栏（154）

| 测试名 | 红灯 | 绿灯 |
|---|---|---|
| `anInsufficientAmountAnswerStillExplainsTheMissingAmountWhenModelTextIsOffTopic` | 模型返回 `insufficientEvidence` 但正文只说“无法确定”，没有说明金额缺口 | 金额问题统一展示费用/金额缺口，并提示补充报价或计费条款 |
| `anAutomaticAmountQuestionWithAnOffTopicAnswerIsKeptAsInsufficientEvidence` | 自动问题把验收日期答案标为 ready | 自动问题复用相关性护栏，降级为依据不足 |
| `anAutomaticKnowledgeAnswerKeepsEveryExplicitPrerequisiteFromTheCitedPassage` | 引用条款但漏掉“测试通过”前提，仍可作为候选答案展示 | 识别测试、确认、验收等资料前提；缺失时降级并列出缺失项，同时保留来源/待核对提示 |

本轮红→绿后完整核心回归为 **154/154**，Release 构建与签名通过；隔离 `qwen2.5:7b` 合成四场景复测通过限定检查。模型检查仍只覆盖固定夹具，不替代真实会议语义、延迟、设备和 A01–A22 验收。后续历史检索和导出补丁将回归提升为 156/156。

## 自动问题补查引用护栏（158）

| 测试名 | 红灯 | 绿灯 |
|---|---|---|
| `aFocusedAutomaticQuestionWithoutKnowledgeCitationCannotBeShownReady` | 通用纪要未返回答案、进入单条自动问题补查时，模型即使没有携带所选资料引用，也可能被标为 ready | 补查分支与主回答分支统一检查资料引用、未核实结论、未解决前提和会议时间线；缺少依据时降级为依据不足并给出可操作提示 |

本轮按红→绿完成；核心回归增至 **158/158**。该修复只收紧自动问题安全边界，不改变会议记录或原始引用；真实模型语义和设备验收仍需按 A-06/A-07 执行。

## 自动问题补查的未经核实结论护栏（159）

| 测试名 | 红灯 | 绿灯 |
|---|---|---|
| `aFocusedAutomaticQuestionWithAnUnverifiedKnowledgeConclusionCannotBeShownReady` | focused 补查携带资料引用但把条件性结论写成确定结论时，可能直接显示 ready | 补查分支识别未核实的资料结论，降级为依据不足并保留引用供用户核对 |

本轮按红→绿完成；核心回归增至 **159/159**。真实模型仍需在固定数据集上做人工语义复核。

## 自动问题补查的冲突资料优先级护栏（160）

| 测试名 | 红灯 | 绿灯 |
|---|---|---|
| `aFocusedAutomaticQuestionCannotSelectAnUnprioritizedKnowledgeConflict` | focused 补查在两份资料冲突且未给出优先级时，可能直接选择其中一版 | 补查分支复用冲突优先级检查，明确提示不能确定并要求核对适用版本 |

本轮按红→绿完成；核心回归增至 **160/160**。真实资料版本和人工确认仍需按 A-07 验收。

## 自动问题时间线事实护栏（161）

| 测试名 | 红灯 | 绿灯 |
|---|---|---|
| `anAutomaticQuestionCannotHideKnownTimelineFactsFromItsAnswer` | 实时自动问题回答可能遗漏会议中已经出现的关键日期，仍显示 ready | 自动问题在进入 ready 前核对相关日期，并把遗漏的会议原话带入“请核对”提示 |

本轮按红→绿完成；核心回归增至 **161/161**。真实模型的时间线覆盖仍需固定数据集人工复核。

## 自动问题未回答状态护栏（164）

| 测试名 | 红灯 | 绿灯 |
|---|---|---|
| `anAutomaticQuestionCannotMarkAnUnansweredQuestionResolved` | 本地 `qwen2.5:7b` 将只有提问、没有后续回答的会议问题标成 `resolved`，界面会误显示为现场已回答 | 领域层要求 `resolved` 必须有同一问题之后、且被引用的非问题发言；否则降为 `insufficientEvidence`，并明确提示尚未听到回答 |
| `reopeningAnUnansweredResolvedQuestionDowngradesItsPersistedStatus` | 旧归档中已保存的错误 `resolved` 状态在重开时仍可能直接展示 | 初始化归档状态时复用同一检查，重开前降级并保留候选文本供核对 |
| `anAutomaticQuestionWithACitedLaterAnswerMayRemainResolved` | 过度收紧护栏可能把确有后续回答的问题也降级 | 只有问题之后存在被引用的非问题发言时，`resolved` 才会保留 |

本轮按红→绿完成；完整核心回归增至 **164/164**。同日隔离 `qwen2.5:7b` 四类合成夹具通过限定检查；夹具仅证明固定数据集的安全边界，不替代真实会议语义、延迟和 A01–A22 人工验收。金额夹具检查同步覆盖“收费/成本/价格”等同义词，避免把有效的费用缺口说明误判为偏题。

## 单参考声纹高置信度护栏（165）

| 测试名 | 红灯 | 绿灯 |
|---|---|---|
| `aSingleRememberedVoiceNeedsHighConfidenceBeforeSuggestingAnIdentity` | 单条记忆声纹只按 0.90 相似度阈值时，0.966 的陌生声线会被推荐为联系人 | 单条记忆声纹要求 0.97 绝对相似度；低置信匹配保留为未知，多条参考仍使用相对 margin |

本轮按红→绿完成；完整核心回归增至 **165/165**。该阈值是防误认的保守护栏，不等同于中文真人声纹质量通过；仍需固定真人数据集重新校准召回率与误认率。

## A17 最新隔离窗口复测

最新独立 QA 包在标准构建目录启动并完成原生复测：设置页辅助功能树显示“界面动效”及系统减少动态效果状态；Tab 可进入秘书提问输入框；Cmd-N 将临时会议标题恢复为“新会议”；归档详情可见秘书问答、依据入口和逐段播放按钮。进一步观察到默认键盘访问下 Tab 在会议名称与秘书提问框之间循环；未切换 macOS 系统设置，完整焦点顺序与实际减少动态效果开关仍待人工复测。

## A17 工作区快捷键增强

最新 QA 包在隔离窗口中验证工作区快捷键：Cmd-1 切换当前会议，Cmd-2 切换会议记录，Cmd-3 切换知识库，Cmd-, 打开设置；前述动作均通过辅助功能树确认目标界面或设置 sheet 已出现。快捷键补充后核心回归仍为 **165/165**。默认 macOS 键盘访问下 Tab 的完整焦点顺序和实际减少动态效果开关仍待用户授权后的人工复测。

## 真实模型边界护栏补强（168）

本轮先用受控本机 `qwen2.5:7b` 合成检查复现三个缺口：自动纪要把明确承诺字段漏在文本里、冲突问题只保留一份资料引用、资料前提降级文案遮蔽已知会议日期。分别加入红灯测试 `aModelOmittingCommitmentFieldsGetsGroundedOwnerAndDeadline`、`aConflictQuestionRetrievesEvidenceFromEverySelectedDocument`、`aConflictAnswerRetainsEveryRelevantSourceWhenTheModelCitesOnlyOne`，再以领域层保守补全、冲突来源完整保留和时间线追加通过绿灯。完整回归从 165 增至 **168/168**；`sh scripts/check-assistant.sh qwen2.5:7b` 最新限定检查通过。声纹探针仍明确复现中文合成声线无法稳定区分，不纳入通过结论。

## 退出提示与隔离 UI 复测

从设置或导出 sheet 触发退出且存在未保存内容时，先结束遮挡 sheet 再展示 `NSAlert` 保存决策，避免退出提示被 sheet 覆盖导致界面停在“正在停止采集”。新 QA 包重新验证了设置动效说明、录音清理后的音频不可用状态和会议回收站入口；默认键盘访问的焦点循环仍按系统行为保留为后续人工验收项。

## 声纹预期人数探针

为验证已有“预期发言人数”设置是否有实际收益，`check-speakers.swift` 增加了 `MEETING_SCRIBE_EXPECTED_SPEAKERS` 隔离参数。中文合成夹具在 `2` 下会内分组从全为 `0` 改为 `0,1,0`，英文夹具通过有限检查；中文跨会议声纹相似度仍不足以安全推荐，因此没有放宽 `SpeakerDirectory` 的 0.97 单参考阈值。

## A17 快捷键可发现性

设置页新增 ⌘N 新建、⌘R 开始、⌘S 停止/归档、⌘1–3 切换工作区和 ⌘, 打开设置的可见说明，并明确其与全键盘访问 Tab 焦点的区别；应用 Debug 构建通过。

随后发现快捷键行的 SwiftUI 动态无障碍标签可能被本地化为 `(shortcut)/(action)` 占位符，改为 `.accessibilityElement(children: .ignore)` 与逐字字符串拼接；源码与 Debug 构建已通过，待新鲜原生 AX 会话确认最终读屏文本。
