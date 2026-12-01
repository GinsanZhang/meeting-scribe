# 实现发现

- macOS arm64，已有 Xcode 与 Swift 6.3.3；项目声明 macOS 14 与 Swift tools 6。
- 当前仅一个可执行目标，无测试目标；依赖 Argmax WhisperKit/SpeakerKit。
- 没有 .codegraph、CONTEXT.md 或新增 ADR/AGENTS 文件。
- tdd 技能要求公共测试边界先确认；提案分为录制工作区、资料库、知识库、会议秘书、声纹目录、应用界面六类。
- 现有源码未经过本机完整编译；需先核对外部 SDK 依赖可用性与资源配置。
- 已完成首次本机编译，解析到 Argmax 1.1.1 与 swift-argument-parser 1.8.2，锁文件纳入后续提交。
- Apple SDK 实际异步名称为 SCShareableContent.excludingDesktopWindows；CoreMedia 缓冲区函数需完整参数标签。依赖源也可从官方仓库核对：https://github.com/argmaxinc/argmax-oss-swift/blob/main/Package.swift 。
- 已补充 Swift 缓存包装脚本与本地应用打包脚本，生成 build/Meeting Scribe.app，签名校验通过。尚未启动采集或模型推理。
- 首个行为测试于确认后运行：缺少 MeetingWorkspace 时红灯；实现重叠音源保留后绿灯。后续发现并修正串行推理阻塞落盘、采集包重复转录、窗口重复内容与启动错误资源泄漏。
- 纯业务与持久化放在 MeetingScribeCore；原有应用目标保留，下一步通过系统/模型适配接入已测服务。测试不依赖模型下载和实际权限。
# 2026-11-30 后续实现

- 原生界面已实际检查：秘书 PNG 在 app 包内通过 NSImage 显式加载后正常显示；SwiftUI 命名资源查找此前显示空白。
- 默认会议存储改为 Application Support/com.meeting-scribe.app/Meetings。旧的 MeetingScribe/Meetings 存在不同格式数据，未改动、迁移或删除。
- 录制核心 22 项行为回归通过；真实录音、模型和长会议验收仍待执行。
- 新增自主纪要、问题/建议、手动问答、人工修订保护和本地保存的 TDD 切片；新增本地 PDF/Markdown/TXT 知识导入、显式范围、版本引用、移除与失败重试。
- 辅助模型通过真实 Ollama /api/chat 与 OpenAI-compatible chat/completions 适配器接入；HTTP 协议测试使用外部网络替身。localhost:11434 未运行，尚无实际模型质量结果。
- 新界面已接线纪要编辑、来源与回听、建议流、手动输入、知识库导入/更新/移除/勾选；这些交互本轮仍待原生 UI 复查。
- API 依据： https://docs.ollama.com/api/chat 、 https://openrouter.ai/docs/api/api-reference/chat/create-a-chat-completion 、 https://docs.siliconflow.cn/docs/api/chat-completions-post 。

# 2026-12-01 运行验证与后续重点

- 用户要求清理时结束两个精确匹配的残留应用进程；随后明确要求启动 app，已重新打包正式应用并通过原生 UI 确认会议准备界面。用户正在查看，继续后台开发，不能改写运行中的应用包或操作其窗口。
- 之前合成语音 fixture.caf 实际为零帧，不能作为转录基准。已用系统 Tingting 声音重新生成 fixture-v2.caf，并用 afinfo 证实 16kHz 单声道 Float32、180501 帧、11.281313 秒；不采集麦克风。基准脚本现在明确拒绝零帧输入。
- 之前 CLI 句柄 25960 / 34866 已不存在，进程表复核没有 benchmark/curl 存活，才重启到句柄 68506（Whisper）及 62877（Ollama 断点下载）。需复核这些当前句柄，不因观察超时重复启动。
- PDF 渲染发现短发言尾字跨页，已用公开导出接口测试复现并修复为优先整段分页，增加页码及绘图状态隔离。合成四页导出通过 Poppler 渲染并逐页检查中文、边界与页码。脚本 scripts/check-export.sh 可复现，不读用户会议。
- 声学回放回声仍是未完成项。Apple 官方说明：AVAudioEngine voice processing 用于回声消除，必须让输入与输出节点同时启用，在引擎停止时配置，仅适用于真实设备而非手动离线渲染。依据：https://developer.apple.com/videos/play/wwdc2019/510/ （154–156 行）及 https://developer.apple.com/documentation/avfaudio/avaudioionode/setvoiceprocessingenabled(_:)
- 下一步应以真实输出参考和 VPIO 为方案推进录制中回放；不能把 excludesCurrentProcessAudio（仅系统回环排除）当作麦克风声学回声已验证，也不能以静音采集或阻止回放替代 F-02。

## 扩展上下文之后的具体缺口

- 当前真实 base 样例已恢复正确日期并消除重复，语义分为四段，但错字尚未达标；最新原始结果 docs/validation/speech-base-clauses.txt。模型输入最多 30 秒、每 5 秒更新仍存在重复推理开销，不能以该短样例证明长会实时性。
- 后续可在公共录制边界先测试慢模型积压：保留所有原音，逐源将尚未处理范围合并为最多 30 秒的请求，只跳过已覆盖的排队任务，不跳过未覆盖音频；可用带时间标注词的 120 秒音频与挂起的外部模型验证。正常跟得上时维持现有更新频率，不以加大固定等待窗口替代实时体验。
- MeetingArchive.save 尚无会议记录版本保护；workspace、音源事件与归档之间的迟到保存可能覆盖新状态。可先用公开操作复现“归档后迟到的收尾快照不能复活旧状态”，再给工作区修改、归档/恢复/音频清理加一致的单调版本及写入保护。旧 JSON 缺少新增字段须继续兼容。
- 保存失败仍主要通过临时 errorMessage 显示，UI 的 review 状态可能仍说“已保存”，且 transcribe 的外层 catch 会把写盘故障说成转录失败。必须补公开保存状态、重试与正确故障类别；用实际目录不可写/恢复的边界测试，不模拟内部资料库。
- 用户选中发言后，该 ID 可能因 ASR 合并进入历史原话。Core.ask 和 PromptInput 仍只从当前 utterances 找选中上下文，需补公共问答回归，明确以历史版本提问时的来源标记，不能要求用户重新粘贴，也不能把旧原话冒充当前结论。
- PromptInput 已排除范围外/过时卡片，但 existingNotes/Assistance 的完整历史未做长度预算；长会需控制发送内容与 Ollama 上下文，保留关键待办/未决问题、选中原话与引用，不靠静默截断。记录所用录音/模型设置元数据也仍待补；密钥与不必要设备标识不得带入模型输入。
- 最新全局回听、旧引用与重试 UI 均只完成编译，需在独立 QA 实际复测。正式应用仍是用户上次打开时的包，未后台覆盖运行中二进制。


## 2026-12-01 长上下文已实现与下一步

- 旧目录长段通过retrievalParentID衍生小块，搜索排除父全文，resolve仍保留父引用；重开只创建一次。确认纪要入口同步分片。
- ChatAssistantModel将待处理发言按14KB消息内容预算分批，单条大文本按约3KB连续片段、同源ID处理；消息预算包括完整系统指令及JSON。手动输入保留选中原话，相关已有条目优先，完整记录不变；说明contextNote随手动/自动结果持久化及接线UI。大到必要内容无法放下时不发HTTP。
- 131新增processedSpeech检查点、AssistantContext.utteranceIDsToProcess与可信适配器processedUtteranceIDs；仅全部片段完成的源才推进。部分失败保留已完结果和源检查点；重开补齐并避免重复。主动generateSummary/取消退出后恢复显式forceRefresh；新增数据正常增量。
- 尚需核验：结构化schema中既有卡片ID是否始终与实际发送的筛选卡片一致（PromptInput会滤stale/已取消范围卡片）；不能把通过样例的HTTP体上界当成所有配置绝对上界。辅助模型所用配置履历未补齐。
- 真实7B费用偏题/引用缺失/冲突选版本依旧不通过。仅靠扩大上下文和prompt调整不能视为事实可靠；14B还在同一校验过的断点下载，不能因为观察超时重启。
- QA130包运行中但CUA无窗口；长会无录音fixture已准备，等界面可读后真实验证。用户录音授权尚待答复。第132项短明确问题检测先红后绿进行中（此前最短6字会漏“为什么？”/“Why?”）。

## 本轮补充

- 会议 `recordingSettings` 现在同时保留辅助服务和模型名；只记录非敏感配置，不记录密钥或设备标识。旧记录解码时两个字段为空，保持兼容。
- `MeetingAssistant.ask` 对金额/费用问题和无优先级的冲突版本增加领域安全检查：不把明显答非所问或擅自选版的文本显示为已就绪事实。
- 配置履历、答非所问和冲突版本三项均有红→绿测试；完整核心回归增至135项，Release独立包验证成功。
