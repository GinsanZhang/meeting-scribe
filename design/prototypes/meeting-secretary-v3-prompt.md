# 第三版：逐段语音回听

使用内置 imagegen 编辑第二版界面，以用户提供的语音片段截图作为控件参考。产物为静态视觉原型，尚未实现录音片段存储或播放功能。

## 交互设计

- 每段发言对应自己的语音片段，展示说话人、时间戳、文本、播放按钮、波形及片段时长。
- 点击播放只回听对应片段，播放按钮切换为暂停；波形以青绿色显示进度，当前段落轻微高亮。
- 切换片段时暂停上一个片段，避免多段同时播放。
- 逐段回听时保持会议录制和实时整理状态可见。

## 完整生成提示词

Use case: ui-mockup / precise-object-edit.
Input image 1: EDIT TARGET, current Meeting Scribe v2 desktop mockup.
Input image 2: visual reference ONLY for per-utterance audio playback control.

Make one targeted edit to image 1: add an individual playable audio snippet to EACH utterance in the '实时转录' area, following the pill-shaped player design in image 2. This is a high-fidelity static design mockup, not running software.

Preserve everything else as closely as possible: the same app window, graphite left navigation, warm ivory surface, teal and apricot colors, typography, autonomous live summary at top, right assistant feed, exact same cute ivory/apricot mascot, source citations, suggested follow-up question and optional composer. Do NOT reintroduce '私密助手' or '仅你可见'. Do NOT replace autonomous assistant activity with user chatbot bubbles.

Within the transcript section, give its three utterance rows enough vertical space for a compact header and text below. Each row header: timestamp and speaker chip on the left; a small horizontal AUDIO PLAYER PILL aligned on the right. Text transcription below on a separate line. Match image 2's key visual: warm pale-gray rounded capsule, circular play button, a short waveform of varied vertical gray bars, and numeric duration. Keep controls refined and small but clearly visible.

Three rows:
14:16 林悦; transcript '客户那边原来约的是下周一上线。'; player shows a triangle PLAY icon, gray waveform, '3.6s'.
14:17 陈宇; transcript '测试还需要两天，周五能发布吗？'; player ACTIVE: a PAUSE icon, waveform whose played portion is teal and remaining portion gray, small precise progress label '1.2 / 4.8s'. Subtle teal row background indicates the currently replaying utterance. Preserve the '已识别问题' inline affordance on this row, positioned under or alongside the question without colliding with the audio player.
14:18 我; transcript '先确认验收和发布是不是同一个节点。'; player shows triangle PLAY icon, gray waveform, '4.2s'.

At transcript header a subtle '逐段回听' hint is enough. Do not add a giant global audio player or obscure ongoing recording. Keep live capture header showing '正在记录 18:42' to indicate utterance playback coexists with live recording.
If necessary slightly compress whitespace above in the summary to increase transcript height, while keeping summary, actionable assistant cards, and the original layout all visible. Use clear visual hierarchy and no overlapping controls. Polished legible Chinese text, native macOS product design, no mockup annotations outside the window, no watermark. Output a landscape full-window screenshot like image 1.
