# 自主会议秘书：第二版视觉原型

使用内置 imagegen，以 meeting-secretary-v1.png 为参考生成。此处的界面和动效关键帧均为设计稿，非已实现功能；动效图是静态分镜，不是视频或 GIF。

## 本轮调整

- 去掉界面上的“私密助手”和“仅你可见”标签；第一阶段仍由用户决定是否发言。
- 实时纪要常驻展示，随会议内容自主更新共识、待办、未决问题。
- 自动识别会议中的问题，结合上下文和知识库准备答案。
- 主动指出值得注意的信息，建议用户进一步追问；手动问答作为补充。
- 保留已认可的小秘书形象，设计四组状态动效。

## 动效方案

| 状态 | 触发 | 动作 | 建议时长 |
|---|---|---|---|
| 聆听 | 会议录音与转录正常运行 | 轻呼吸、偶尔眨眼、微微朝声音方向倾身 | 3.2 秒循环 |
| 整理纪要 | 新的纪要内容完成更新 | 目光朝向内容，线条收拢成列表，轻点头确认 | 1.4 秒单次 |
| 发现问题 | 识别出新的会议问题或有依据的提醒 | 轻抬头、好奇倾斜，问题符号转为建议气泡 | 0.9 秒单次 |
| 答案就绪 | 有依据的答案准备完成 | 看向来源、转回用户、点头，出现简短回应气泡 | 1.2 秒单次 |

动效触发后回到聆听。同类事件合并呈现，避免每段转录都打断注意力。“整理纪要”与“答案就绪”的完成动作仅在内容已就绪时触发；等待时不伪装完成。减少动态效果模式用静态表情和状态文字替代位移。第一阶段的回应气泡代表界面中的建议，不代表向会议发声。

## 界面生成提示词

Use case: ui-mockup. Input image 1 is the previous app mockup, an EDIT TARGET for product layout and a strict identity reference for its ivory pebble mascot with tiny brown eyes and apricot ear-like detail.
Redesign this macOS desktop interface to visibly center AUTONOMOUS live meeting assistance, not a user-initiated chatbot. Preserve the established premium warm-ivory, graphite and restrained teal aesthetic, native window styling, and EXACT same mascot identity/material/body/face. Improve information hierarchy. Chinese text must be crisp, professionally typeset, readable.

Deliver one large high-resolution landscape flat app screenshot, about 16:10, app filling canvas, no hardware, no perspective, no external annotations.
REMOVE the phrases '私密助手' and '仅你可见' and all lock badges entirely. No privacy marketing. No giant user query bubble. The secretary is automatically working while the meeting proceeds.

Layout: narrow graphite left nav about 13% width, spacious light main workspace about 51%, warm light assistant activity pane about 36%. Header 'Meeting Scribe' and compact meeting title '产品周会', live recording indicator '正在记录 18:42', small real waveform, stop button. Left nav '当前会议', '会议记录', '知识库', two recent meetings, simple settings below. No excessive navigation.

The main workspace prominently shows LIVE AUTOMATIC SUMMARY, not hidden behind a tab. Top heading '实时纪要', small active indicator '自主整理中' and '刚刚更新'. A spacious sophisticated document-like area, not a grid of metric cards:
Topic line '当前议题 · 上线时间与验收安排'
section '已达成共识' with two short bullets '发布前完成性能验证' and '客户确认后再锁定上线时间'.
section '待办事项' with compact rows '陈宇 · 补充性能测试结果' and '林悦 · 与客户确认交付安排', small neutral status '待确认'.
section '未决问题' with a warm amber thin left rule '周五发布，还是周一上线？'. Tiny '新增' next to latest sentence and a delicate teal highlight visibly illustrating autonomous incremental updates.
Below a divider, heading '实时转录' with only three roomy speaker rows and timestamps:
'14:16 林悦' / '客户那边原来约的是下周一上线。'
'14:17 陈宇' / '测试还需要两天，周五能发布吗？'
'14:18 我' / '先确认验收和发布是不是同一个节点。'
The question in the 14:17 row is softly underlined teal and has a small pill '已识别问题' with a subtle visual link to assistant pane.

Right assistant pane: header '我的秘书', a modest 3D same ivory/apricot mascot in alert listening pose, and '我在跟进，重点会自动整理。' Under this, a clean vertical feed of THREE clearly distinguished autonomous assistant activities, naturally separated, restrained shadows and radii:
1. Teal accent label '会议问题 · 自动识别', time '刚刚'; heading '周五能发布吗？'; a finished short draft answer '现有记录约定：周五验收、周一上线。是否提前发布，还需确认测试结果与客户安排。'; source link '客户沟通纪要 · 11月27日 ↗'; small '复制建议' action. Visually this was generated automatically without any user asking.
2. Apricot accent label '主动提醒'; heading '验收和上线可能被混用了'; body '历史纪要将两者分开，建议先对齐时间节点。'; small clickable '查看依据'.
3. Label '建议你追问'; text '性能验证能否在周五验收前完成？'; compact actions '标记已问' and '忽略'. This is a suggested question for the user, not an automatic public speech.
Keep these compact but with legible type, avoid overcrowding or walls of text.
Bottom context chip '知识库 · 产品项目' and small manually accessible composer '也可以直接问我…' with send arrow, visually secondary to autonomous feed. No automatic public send or join-meeting controls because this is stage 1.

Communicate ongoing autonomous summary, automatic question recognition and prepared answers, proactive knowledge-grounded advice, suggested follow-up questions, and optional manual Q&A, all in ONE believable productive screen. Beautiful intentional spacing, fine separators, warm personal character, restrained technology, real affordances. No irrelevant charts, neon, purple gradient, giant robot, stock photos, watermarks.

## 动效关键帧生成提示词

Use case: identity-preserve / motion design storyboard.
Input image 1 is a STRICT CHARACTER IDENTITY AND MATERIAL REFERENCE only. Create a new polished motion-design keyframe board for the same little personal digital secretary mascot shown in the upper-right of that interface: warm ivory squishy rounded pebble body, two small expressive dark brown oval eyes, tiny apricot ear/fin-like side detail, no limbs, no clothing, no robot helmet. Preserve exact identity, proportions, colors and ceramic/soft-touch 3D material across ALL poses. Do not invent a different animal or a humanoid.

One high-resolution landscape image, about 3:2, clean warm ivory studio background, soft realistic shadows, elegant tiny teal and graphite Chinese headings, professional product motion specification board. Header '小秘书 · 动效设计'. Subtitle '轻动作，有回应，不打断'. FOUR horizontal rows, each with a label on the far left and FOUR generously spaced, equally sized character KEYFRAMES from left to right. Small subtle arrows and time labels connect frames, clearly a sequence, not unrelated logo variants. Total 16 mascot poses. Consistent camera, body scale, lighting, baseline, and matched recognizable silhouette across poses. No app screenshot here. Keep boards sparse and readable with generous spacing.

ROW 1 title '01 聆听', caption '轻呼吸 · 偶尔眨眼', timing '循环 3.2s'.
Four frames: neutral friendly open-eyed posture; subtle inhalation with tiny lift and slight expanded body; blink eyes into shallow curves and tiny head tilt toward sound; return precisely to neutral for seamless loop. Small subtle teal sound-wave marks near side expand then fade. Low-amplitude calm movement.

ROW 2 title '02 整理纪要', caption '收拢重点 · 轻点确认', timing '单次 1.4s'.
Four frames: eyes glance toward a few small floating horizontal line glyphs; gentle lean as teal lines move neatly into alignment; soft downward nod as lines form a short ordered list; return to neutral with a small completed teal check glyph. The glyphs are UI-style abstract lines, not props in hands. This represents automatic live summary.

ROW 3 title '03 发现问题', caption '抬头察觉 · 给出建议', timing '单次 0.9s'.
Four frames: listening neutral; small upward lift and widened curious eyes; tilt 8 degrees with one small warm apricot question mark appearing beside head; soft settle with a small suggestion bubble and calm confident eyes. Suggestion bubble has a tiny abstract light cue, not actual words. No alarm or aggressive bouncing.

ROW 4 title '04 答案就绪', caption '轻轻点头 · 等你回应', timing '单次 1.2s'.
Four frames: thoughtful eyes glance sideways toward two abstract source tags; body turns gently forward; friendly blink and small affirmative nod, a tiny teal speech bubble appears; return neutral open eyes, waiting. Important: in stage 1 this is private prepared text, NOT the mascot publicly speaking.
Footer small typography '触发一次后回到聆听 · 支持减少动态效果'. Avoid oversized halos, sparkles everywhere, bright neon, plastic robot styles, inconsistent mascot redesign. Let changes in eye expression, squash/stretch, tilt, and compact contextual glyphs communicate distinct personality and function. No watermark.
