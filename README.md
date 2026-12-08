# meeting-scribe

Your personal digital secretary: responsible for recording meetings in real time and helping answer questions using the meeting context and your knowledge base. First, it privately advises you; in the next stage, it can directly participate in the meeting.

Native macOS app for online calls and in-person meetings. Transcription and assistant inference use online services; recordings and meeting archives are stored locally. An optional Tencent Cloud speaker-separation path is experimental and has not been validated against the real service.

## Product direction

During a meeting, recording every word is only the foundation. You also need to follow the discussion, recall earlier decisions, find supporting information, and formulate an answer while the discussion continues.

Meeting Scribe is a personal digital secretary that supports you during that work. It develops in two stages, sharing a foundation of live meeting context and knowledge-base support. Post-meeting summaries remain useful, but the product's focus is assistance during the meeting.

### Two product stages

| | Stage 1: private advisor (current focus) | Stage 2: meeting participant (next stage) |
|---|---|---|
| Role | Listen, record, and privately help you understand and respond | Directly participate in the meeting as your digital secretary |
| Questions and answers | Automatically recognize meeting questions and prepare suggestions; you can also ask manually | The secretary can respond to participants' questions and contribute to the discussion directly |
| Who speaks | You decide whether and how to use each suggestion | The secretary can speak in the meeting within the participation mode you choose |
| Shared foundation | Live record, meeting context, knowledge-base retrieval, supporting sources | Builds on the same record, context, knowledge, and sources |

Stage 1 is the current implementation scope. Its native interface and core recording and assistant flows are under development; online speaker diarization, cross-meeting voiceprint recognition, real-device validation, model quality, latency, and full acceptance remain incomplete. Stage 2 adds actual participation; its meeting connection, voice output, and rules for when to speak will be designed separately.

### Stage 1 capabilities (target experience)

- **Real-time record**: capture the discussion with timestamps and speaker labels, keeping track of topics, decisions, open questions, and commitments as the meeting develops.
- **Ask during the meeting**: ask questions such as “What did we agree earlier?”, “Why is this proposal different?”, or “What still needs a decision?” without interrupting the discussion.
- **Help answer meeting questions**: automatically identify questions raised in the discussion, prepare source-backed answers, and suggest useful follow-up questions. You can also ask manually. You review suggestions and decide whether and how to speak; in Stage 1, the assistant does not automatically speak or send messages to participants.
- **Knowledge-base support**: retrieve relevant material from your selected documents, previous meeting records, and project knowledge. Answers should cite the supporting source or meeting passage and make missing information clear.
- **Meeting follow-through**: turn the discussion into a summary, decisions, action items, and unresolved questions that can support later meetings.

Example: someone asks why a delivery date changed. The secretary recognizes the question, combines the current discussion with a relevant project record, and shows a suggested response with its supporting sources. You can ask follow-up questions at any time.

### Interaction principles

- The assistant serves the individual user. In Stage 1, responses and suggestions are private, and the user controls what is shared. Stage 2 adds direct participation in a user-selected mode.
- The ongoing meeting supplies context, so users should not need to repeatedly paste or explain the discussion.
- Distinguish what was said in the meeting, what comes from the knowledge base, and what is an inference. Do not invent decisions, owners, deadlines, or supporting facts.
- Keep the record usable while answers are being generated; assistant requests must not interrupt audio capture or transcription.
- Audio segments are sent to the configured online transcription service. Assistant requests send relevant meeting excerpts and selected knowledge passages to the chosen online assistant provider. Credentials are stored in an application-managed JSON file in a user-only Application Support directory. Enter previously saved keys again in Settings when moving from an older build.

## Meeting scenarios

| | Online meeting | In-person meeting |
|---|---|---|
| Audio | Mic + system audio, two channels | Single mic, room audio |
| Who is speaking | Partly free: mic = you, system = others | Must come from voice analysis |
| Current speaker labels | “You” for mic, “Other” for system audio | Unknown speaker; assign identities manually per segment |

Both scenarios feed the same assistant experience. The default SiliconFlow path does not automatically distinguish in-person speakers or individual remote participants. A system-audio channel may contain several people. An experimental Tencent Cloud path produces provisional speaker labels and supports explicitly requested voiceprint enrollment and candidate matching. Both have only been tested using simulated services and require real-service validation.

## Architecture

The current Stage 1 implementation combines capture, transcription, speaker identity, a persistent local archive, and a private meeting assistant:

```
Mic ─────────────┐
                 ├─► Capture (ScreenCaptureKit / AVAudioEngine)
System audio ────┘
                        │
                        ├─► Transcription: SiliconFlow online speech API
                        │   or experimental Tencent Cloud streaming ASR
                        │
                        ├─► Speaker identity: mic-vs-system channel labels
                        │   and manual per-segment association
                        │
                        └─► Assistant: OpenRouter / SiliconFlow,
                            key stored in the app's local configuration
```

- **App**: Swift / SwiftUI, native. No Electron.
- **Capture**: ScreenCaptureKit for system audio (audio-only stream; still needs Screen Recording permission), AVAudioEngine for mic.
- **Transcription**: SiliconFlow SenseVoiceSmall by default, with TeleSpeechASR also selectable; experimental Tencent Cloud streaming is an alternative. Audio is converted to 16 kHz mono before it is sent to the selected service.
- **Speaker identity**: manual association is available. Experimental Tencent Cloud separation and explicitly requested cross-meeting voiceprint candidates have simulated coverage only and require user confirmation.
- **Assistant**: OpenRouter or SiliconFlow online models. Manage API keys in Settings.
- **Storage**: meeting records, transcript revisions, audio tracks, assistant state, speaker links, remembered voice references, and imported knowledge are persisted locally. Audio cleanup is opt-in and scoped to archived recordings.
- **Data sent to services**: transcription sends recorded audio to the selected provider, SiliconFlow by default or Tencent Cloud when explicitly selected. Retrying failed transcription sends audio to SiliconFlow. Assistant requests send relevant transcript and selected knowledge excerpts to the configured assistant provider. The app stores the recording and archive locally; online requests can incur provider charges.

The Stage 1 assistant extends this pipeline:

```
Live transcript ──► Meeting context ──────────┐
                                           │
Selected knowledge base ──► Retrieval ──────┼─► Answer generation
                                           │         │
Your question / selected meeting question ─┘         ▼
                                             Private response
                                             + supporting sources
```

Meeting context management, autonomous live summaries and suggestions, knowledge-base ingestion and retrieval, source citations, and the question-and-answer UI are implemented for the current Stage 1 scope. The app supports local PDF/Markdown/TXT import, explicit per-meeting knowledge scope, evidence inspection, playable speech evidence, revision protection, and local archive/recovery. Real-device audio quality, end-to-end latency, broad model quality, and the complete A01–A22 acceptance pass remain validation work rather than claims made by the automated suite.

Stage 2 will extend the same context and answer-generation foundation with meeting participation and voice output. The connection mechanism and speaking behavior are not yet specified or implemented.

## Roadmap

### Stage 1 — Private advice (current focus)

1. **Reliable meeting foundation**: stabilize capture start/stop and timing, preserve both online audio sources, and keep speaker alignment and recovery evidence reliable.
2. **Private live assistant**: autonomously update meeting notes, recognize questions, prepare suggested responses and follow-up questions, support manual Q&A, and link answers back to relevant transcript passages and playable utterance audio.
3. **Knowledge-base grounding**: ingest selected reference material, retrieve it alongside meeting context, and provide source-backed answers with clear handling of missing or conflicting information.
4. **Continuity across meetings**: save and retrieve meeting records, decisions, action items, and unresolved questions so later meetings can use that context.

### Stage 2 — Direct meeting participation (next stage)

- Connect the digital secretary to the meeting as a participant, building on the Stage 1 record, context, and knowledge-base capabilities.
- Add voice output so it can answer questions and contribute directly to the discussion, while continuing to record the meeting.
- Define how the user selects the participation mode and when the secretary takes a turn, including how it handles interruptions and returns control to the user.

These are two product stages, not released versions. Development is currently focused on Stage 1; Stage 2 is the subsequent direction. More advanced diarization and recognition of known speakers can improve the shared foundation as the assistant develops.

## Status

Stage 1 implementation is active: SwiftPM package, macOS 14+, Swift 6. The app records locally, uses online transcription, shows playable speech snippets, prepares minutes and answers using online models, supports selected knowledge and citations, and preserves recoverable meeting history. Full Stage 1 acceptance is incomplete; Stage 2 direct participation remains future work.

- **Capture**: mic via AVAudioEngine, system audio via ScreenCaptureKit (audio-only stream), both converted to 16 kHz mono
- **Transcription**: SiliconFlow online speech API with quiet-boundary chunking, or experimental Tencent Cloud streaming
- **Speaker identity**: channel labels and manual association; Tencent Cloud separation is unverified against the real service, and cross-meeting voiceprint recognition remains unfinished
- **Summary and Q&A**: OpenRouter / SiliconFlow via online chat completions
- **UI**: SwiftUI — meeting setup, live minutes, question/suggestion feed, playable transcript rows, manual speaker association, knowledge scope, evidence review, editing, archive/recovery, export, and settings

### Build

```sh
open Package.swift   # in Xcode 16+, macOS 14+
```

Select the MeetingScribe scheme and run. Configure a SiliconFlow API key for transcription and an online assistant provider and model in Settings. The optional experimental Tencent Cloud transcription path requires its own credentials; retrying failed transcription still uses SiliconFlow. Recording requires microphone permission and, when system audio is enabled, screen recording permission. The active workflow requires network access and does not download local speech models.

For command-line development, use `sh scripts/swift.sh build`. To create a signed local application bundle with the microphone usage description, run `sh scripts/build-app.sh`, then open `build/Meeting Scribe.app`. These scripts keep package and compiler caches in writable locations; the current package has no third-party model/runtime dependency.

To verify the production bundle remains online-only, run `sh scripts/check-release-online-only.sh`; it rebuilds the Release app, verifies its signature, and rejects local model endpoint markers.

The app compiles on macOS with Swift 6.3.3 and has a signed Release build. Core behavior is covered by the current automated suite; real-device recording, permissions, model quality, latency, and full acceptance remain explicitly tracked validation work. See the [development status](docs/development-status.md), [requirements](docs/requirements.md), and [TDD boundaries](docs/testing-strategy.md).

## Product and interaction designs

The [product requirements](docs/requirements.md) define the Stage 1 scope, feature behavior, current implementation gaps, and open decisions. The [acceptance scenarios](docs/acceptance-scenarios.md) provide the checklist, while the [acceptance evidence matrix](docs/acceptance-evidence-matrix.md) records what is covered and what still requires real-device or model validation.

Current direction: support both meeting modes; import local knowledge files; record locally and use online transcription and assistant models; provide moderately proactive suggestions; retain recordings locally unless the user deletes them or enables a retention period. Manual speaker association is available; cross-meeting recognition remains outstanding. The requirements document records the remaining usage information and engineering details separately.

See the [design gallery](design/README.md) for the latest product concept, mascot motion keyframes, and six key interaction screens: meeting setup, voiceprint association, knowledge-base selection, source inspection, live minutes editing, and post-meeting archiving. The [interaction flow notes](design/interaction-flows.md) describe transitions and edge states. The images are static visual references; the corresponding Stage 1 flows are implemented in the native app, subject to the validation boundaries in [development status](docs/development-status.md).

## License

MIT
