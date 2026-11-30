# meeting-scribe

Your personal digital secretary: responsible for recording meetings in real time and helping answer questions using the meeting context and your knowledge base. First, it privately advises you; in the next stage, it can directly participate in the meeting.

Native macOS app for online calls and in-person meetings. On-device first, cloud optional.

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

Stage 1 is the current product development scope, not a claim that these features are already implemented. Stage 2 adds actual participation; it is more than an improved private suggestion interface. Its meeting connection, voice output, and rules for when to speak will be designed separately.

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
- Local processing is the default. Cloud assistance is an explicit choice, with visibility into which transcript excerpts and knowledge-base content are sent.

## Meeting scenarios

| | Online meeting | In-person meeting |
|---|---|---|
| Audio | Mic + system audio, two channels | Single mic, room audio |
| Who is speaking | Partly free: mic = you, system = others | Must come from voice analysis |
| Current speaker labels | “You” for mic, “Other” for system audio | SpeakerKit labels inferred from audio |

Both scenarios feed the same personal assistant experience. In-person meetings need audio-based speaker diarization because participants share a microphone. Online channel labels distinguish you from remote audio, but do not yet distinguish individual remote participants.

## Architecture

The current scaffold implements capture, transcription, speaker labeling, and summaries:

```
Mic ─────────────┐
                 ├─► Capture (ScreenCaptureKit / AVAudioEngine)
System audio ────┘
                        │
                        ├─► Transcription: WhisperKit (Core ML, on-device)
                        │   6 s windows with 1 s overlap, live transcript
                        │
                        ├─► Diarization: SpeakerKit (in-person meetings)
                        │   on the same chunks, aligned by time overlap
                        │   Online: mic-vs-system channel labels
                        │
                        └─► Summarization: local model (Ollama)
                            or cloud (OpenRouter / SiliconFlow),
                            key stored in macOS Keychain, never in repo
```

- **App**: Swift / SwiftUI, native. No Electron.
- **Capture**: ScreenCaptureKit for system audio (audio-only stream; still needs Screen Recording permission), AVAudioEngine for mic.
- **Transcription**: WhisperKit, using on-device Whisper through Core ML. Audio is converted to 16 kHz mono before windowing.
- **Diarization**: SpeakerKit on individual chunks, with speaker labels aligned to transcript segments by timestamp. Cross-chunk speaker consistency and streaming diarization need further work.
- **Summaries**: local-first via Ollama; cloud via OpenRouter or SiliconFlow when the user wants a bigger model. API keys live in Keychain / Settings UI only.
- **Storage today**: transcript segments and summaries are held in memory. Meeting history, audio-file storage, and knowledge-base storage are not implemented.
- **Privacy today**: transcription and diarization run locally after model downloads. Choosing a cloud summarizer sends the transcript text to that provider. API keys are stored in macOS Keychain.

The planned Stage 1 assistant extends this pipeline:

```
Live transcript ──► Meeting context ──────────┐
                                           │
Selected knowledge base ──► Retrieval ──────┼─► Answer generation
                                           │         │
Your question / selected meeting question ─┘         ▼
                                             Private response
                                             + supporting sources
```

Meeting context management, autonomous live summaries and suggestions, knowledge-base ingestion and retrieval, source citations, and the question-and-answer UI are planned capabilities, not part of the current scaffold. Knowledge-base formats and connectors, retrieval technology, and the timing and frequency of proactive suggestions need implementation design. The visual prototypes propose an initial interaction flow.

Stage 2 will extend the same context and answer-generation foundation with meeting participation and voice output. The connection mechanism and speaking behavior are not yet specified or implemented.

## Roadmap

### Stage 1 — Private advice (current focus)

1. **Reliable meeting foundation**: compile and validate the scaffold, stabilize capture start/stop and timing, preserve both online audio sources, and make speaker alignment reliable.
2. **Private live assistant**: autonomously update meeting notes, recognize questions, prepare suggested responses and follow-up questions, support manual Q&A, and link answers back to relevant transcript passages and playable utterance audio.
3. **Knowledge-base grounding**: ingest selected reference material, retrieve it alongside meeting context, and provide source-backed answers with clear handling of missing or conflicting information.
4. **Continuity across meetings**: save and retrieve meeting records, decisions, action items, and unresolved questions so later meetings can use that context.

### Stage 2 — Direct meeting participation (next stage)

- Connect the digital secretary to the meeting as a participant, building on the Stage 1 record, context, and knowledge-base capabilities.
- Add voice output so it can answer questions and contribute directly to the discussion, while continuing to record the meeting.
- Define how the user selects the participation mode and when the secretary takes a turn, including how it handles interruptions and returns control to the user.

These are two product stages, not released versions. Development is currently focused on Stage 1; Stage 2 is the subsequent direction. More advanced diarization and recognition of known speakers can improve the shared foundation as the assistant develops.

## Status

Initial recording/transcription scaffold landed (2026-11-19): SwiftPM package, macOS 14+, Swift 6. Development is focused on the Stage 1 private advisor; live Q&A and knowledge-base integration have not been implemented. Stage 2 direct meeting participation is future work.

- **Capture**: mic via AVAudioEngine, system audio via ScreenCaptureKit (audio-only stream), both converted to 16 kHz mono
- **Transcription**: WhisperKit (on-device Whisper, Core ML) on 6 s windows with 1 s overlap
- **Diarization**: SpeakerKit (Pyannote backend) on the same chunks for in-person meetings, aligned onto the transcript by time overlap; online meetings use the mic-vs-system channel split
- **Summary**: local Ollama, or OpenRouter / SiliconFlow via OpenAI-compatible chat completions; keys in the Keychain
- **UI**: SwiftUI — record/stop, live transcript with speaker chips, summary pane, settings (provider, models, keys, expected speaker count)

### Build

```sh
open Package.swift   # in Xcode 16+, macOS 14+
```

Select the MeetingScribe scheme and run. First run downloads the Whisper model (~145 MB for base) and the SpeakerKit models from Hugging Face, then works offline. First run will also prompt for microphone and screen recording permission.

For command-line development, use `sh scripts/swift.sh build`. To create a signed local application bundle with the microphone usage description, run `sh scripts/build-app.sh`, then open `build/Meeting Scribe.app`. These scripts keep package and compiler caches in writable locations; `Package.resolved` records the dependency versions.

The scaffold now compiles on macOS with Swift 6.3.3 after correcting the initial API call sites. Recording, model inference, permissions, and the new product requirements still need behavioral and runtime validation. See the [development status](docs/development-status.md) and [proposed TDD boundaries](docs/testing-strategy.md).

## Product and interaction designs

The [product requirements](docs/requirements.md) define the Stage 1 scope, feature behavior, current implementation gaps, and open decisions. The [acceptance scenarios](docs/acceptance-scenarios.md) provide a checklist for future implementation validation.

Confirmed defaults: support both meeting modes; begin with local knowledge-file import while identifying the user's existing sources; record and transcribe locally with a choice of local or cloud assistance; provide moderately proactive suggestions; ship manual speaker association before cross-meeting recognition; retain recordings locally unless the user deletes them or enables a retention period. The requirements document records the remaining usage information and engineering details separately.

See the [design gallery](design/README.md) for the latest product concept, mascot motion keyframes, and six key interaction screens: meeting setup, voiceprint association, knowledge-base selection, source inspection, live minutes editing, and post-meeting archiving. The [interaction flow notes](design/interaction-flows.md) describe transitions and edge states. These are static design targets, not implemented features.

## License

MIT
