# UI 与设计稿 1 比 1 还原度检查报告

日期：2026-12-18。本文对照 [设计索引](../design/README.md) 中的 8 张静态设计图（[主界面 v3](../design/prototypes/meeting-secretary-v3.png)、[01 会前准备](../design/interactions/01-meeting-setup.png) ~ [06 会后归档](../design/interactions/06-meeting-archive.png)、[小秘书动效关键帧](../design/prototypes/secretary-motion-v1.png)）与当前 `Sources/MeetingScribe/Views/` SwiftUI 实现逐项比对。

> 说明：本次核对基于代码与设计稿 1:1 对照及 `sh scripts/swift.sh build` / `sh scripts/swift.sh test`（284 项通过）结果；未启动桌面窗口做运行时像素截屏比对。

## 总体结论

**视觉语言与核心组件已还原约 80%，但“结构级布局”和“局部交互控件”尚未达到 1:1 还原。**

- **已还原部分**：深石墨绿顶栏/侧边栏 + 暖米白纸张底色 + 青绿/浅杏语义色（[MeetingTheme.swift](../Sources/MeetingScribe/Views/MeetingTheme.swift)）、圆角卡片边框、波形胶囊播放器、小秘书形象及 4 组眨眼/呼吸/提示动效、6 个核心场景的功能模块均已落地。
- **核心未还原点**：主要集中在**页面跳转/抽屉替换方式**（设计图是左侧切单栏、右侧整栏替换；实现用半透明遮罩抽屉覆盖）、**会议记录三栏与设计图两栏的差异**、**多出的辅助/操作按钮导致视觉变重**，以及个别设计图元素缺失（`新增`提示条、联系人`试听已存声纹`、上传百分比进度条、整场音频回听进度条）。

---

## 逐屏 1 比 1 对比

### 0. 全局顶栏与侧边栏（对比全套设计图）

- **对应源码**：[ContentView.swift](../Sources/MeetingScribe/Views/ContentView.swift)、[WindowControls.swift](../Sources/MeetingScribe/Views/WindowControls.swift)
- **已还原**：交通灯自绘、小秘书 Logo + `Meeting Scribe | <会议标题>`、深色侧栏导航高亮、`最近的会议` 与左下角 `设置`。
- **差异**：
  1. **顶栏右侧多出控件**：设计图顶栏右侧全程留白；代码在 `topBar` 右侧加了 `正在记录` 状态提示和设置图标按钮。
  2. **顶栏小秘书未裁剪溢出**：`SecretaryImage().frame(width: 36, height: 30).scaleEffect(1.55)` 未加裁剪，视觉尺寸会超出 46pt 顶栏高度。
  3. **侧栏多出“新建会议”按钮**：设计图左侧栏底部在分割线上方只有 `最近的会议` 和底部的 `设置`，代码中 `sidebar` 多了一个 `新建会议` 按钮。

### 1. 主界面 · 录制中（对比 [meeting-secretary-v3.png](../design/prototypes/meeting-secretary-v3.png)）

- **对应源码**：[ContentView.swift](../Sources/MeetingScribe/Views/ContentView.swift)、[MinutesPane.swift](../Sources/MeetingScribe/Views/MinutesPane.swift)、[SpeechSnippetRow.swift](../Sources/MeetingScribe/Views/SpeechSnippetRow.swift)、[AssistantFeed.swift](../Sources/MeetingScribe/Views/AssistantFeed.swift)
- **已还原**：三栏比例（右栏约 39%）、`实时纪要` + 绿点胶囊 + 录制计时/波形/红框停止胶囊、`当前议题` 浅青绿横幅、`已达成共识`/`待办事项`/`未决问题` 配色与排版、`实时转录 🎧 逐段回听`、播放高亮与 `1.2 / 4.8s` 进度、右侧 `✦ 我的秘书`、三类卡片配色与按钮、`也可以直接问我…` 输入框。
- **差异**：
  1. **缺少底部“新增：…”动态提示横幅**：设计图 `未决问题` 下方有一条浅青绿横幅（`✦ 新增：根据最新发言，已补充对验收与发布节点的确认讨论。` + 右侧 `新增` 胶囊），当前实现缺失。
  2. **纪要条目常驻灰底按钮过多**：`noteMicroActions` 在每条议题、共识、待办、未决问题旁都常驻显示了 `依据`、`编辑` 小按钮，设计图中这些行内保持干净。
  3. **纪要标题栏多出“刷新”按钮**：`liveMeetingHeader` 在停止胶囊右侧多加了一个 `↻` 按钮。
  4. **纪要区高度上限锁死为 290pt**：`MinutesPane` 限制了 `.frame(minHeight: 150, maxHeight: 290)`，内容较多时会提前出现内嵌滚动条。
  5. **转录行卡片化过重**：设计图普通转录行（如 14:16、14:18）是无边框轻分隔，仅正在播放/重点行呈浅青绿卡片；`SpeechSnippetRow` 给每条都加了圆角边框卡片，且未播放的 `WaveformPillPlayer` 多了一层描边。
  6. **右侧“我的秘书”栏多余控件**：
     - `AssistantFeed` 顶部多了一整行 `问题与建议` + 滑块 + `暂停建议`（设计图小秘书下方直接出卡片）。
     - 问题卡右下角多了一行 `忽略` 按钮；提醒卡左下角多了一个 `忽略` 按钮（设计图卡片底部分别只保留 `来源 + 复制建议` 和 `查看依据 >`）。
     - 底部 `知识库` 胶囊文案多了 `（X 份）`，点击后整页跳转到知识库 Tab，而非设计图中的下拉选择器样式。

### 2. 01 · 会前准备（对比 [01-meeting-setup.png](../design/interactions/01-meeting-setup.png)）

- **对应源码**：[PreparationView.swift](../Sources/MeetingScribe/Views/PreparationView.swift)
- **已还原**：左表单 + 右 356pt 面板、小秘书问候语、会议名称、线上/线下卡片式单选、麦克风与系统音卡片、知识库列表与 `更换资料`、自主辅助 3 开关、`会议准备` 清单与底部 `取消`/`开始会议`。**整体还原度最高。**
- **差异**：
  1. 系统音右侧状态文案设计图为 `✓ 已授权`，代码为 `✓ 已开启` / `已关闭`。
  2. `检查音源` 按钮左侧多了一句 `开始时会由 macOS 请求所需的录音权限。`，设计图左侧留白。
  3. 知识库清单每行右侧多显示了 `v1` 版本号。
  4. `自主辅助` 标题行右侧多出 `在线服务设置` 链接。
  5. 右侧清单第 4 项设计图为 `本地转录模型已就绪`，代码因纯在线化调整为 `在线服务配置已就绪` + 两行模型副标题（属业务变更适配）。
  6. 右侧底部提示上方多了一条明显 `Divider()`，且提示语增加了隐私/流量说明。

### 3. 02 · 声纹关联（对比 [02-voiceprint-linking.png](../design/interactions/02-voiceprint-linking.png)）

- **对应源码**：[WorkspaceDrawer.swift](../Sources/MeetingScribe/Views/WorkspaceDrawer.swift)、[SpeakerLinkSheet.swift](../Sources/MeetingScribe/Views/SpeakerLinkSheet.swift)
- **已还原**：`关联声纹` 标题 + 右上角小秘书、说话人杏色胶囊、宽版波形播放器、联系人单选行（带 `推荐匹配 · 待你确认`）、`确认后：说话人 X → Y · 更新 N 段` 青绿提示条、底部 `不是同一个人？拆分片段` + `取消` + `确认关联`。
- **差异**：
  1. **左侧栏未切换为纯“实时转录”**：设计图左侧只展示通栏 `实时转录` 以便对照全段发言；实现中 `WorkspaceDrawerOverlay` 用 7% 黑遮罩半覆盖在原工作区上，左侧露出的仍是折叠后的 `实时纪要 + 转录`。
  2. **缺少联系人“▶ 试听已存声纹”按钮**：`contactRow` 右侧仅展示静态胶囊 `已存声纹参考`，没有可点击的播放/试听按钮。
  3. **“应用范围”单选排列方向相反**：设计图两项**上下垂直排列**；代码用 `HStack` 放在了同一行。
  4. **新建联系人触发受限**：设计图是独立的 `搜索联系人` 框和 `+ 新建联系人` 按钮；代码把搜索框作为新建名称输入框，空输入时 `+ 新建联系人` 按钮被禁用。
  5. **多出“查找声纹候选”按钮及长说明**：在 `记住此人的声纹` 同行右侧多出一个胶囊按钮和实验性功能提示（属在线声纹方案适配）。

### 4. 03 · 知识库（对比 [03-knowledge-base.png](../design/interactions/03-knowledge-base.png)）

- **对应源码**：[KnowledgeWorkspace.swift](../Sources/MeetingScribe/Views/KnowledgeWorkspace.swift)
- **已还原**：顶部标题与 `+ 导入资料` 主按钮、左文件夹栏 + 中表格卡片 + 虚线拖拽区 + 小秘书提示 + 右 `关联到当前会议` 栏（308pt）、PDF/MD/TXT 彩色角标、`可检索`/`导入失败` + `重试`、底部搜索框。
- **差异**：
  1. **表格列字段与副标题不一致**：设计图列头为 `[全选框] 资料 | 状态 | 更新时间 v`，文件副标题为 `PDF · 2.8 MB · 12 页`；代码列头为 `资料 | 状态 | 版本`，副标题为 `X 段原文`（`KnowledgeDocument` 模型未记录文件体积与更新时间）。
  2. **“正在整理…”缺少线性进度条与百分比**：设计图是横向青绿进度条 + `68%`；代码仅显示不确定转圈 `ProgressView()`。
  3. **拖拽区与小秘书排版方向不同**：设计图拖拽框为居中大图标上下排版，下方小秘书气泡居中；代码均为左对齐横向紧凑排版。
  4. **右侧栏按钮与列表样式差异**：设计图底部按钮是 `保存关联` + `取消`；代码是 `保存关联`/`已同步关联` + `清空筛选`，且右侧文档列表每一项都套了独立白底圆角框（设计图是无内框分隔行）。

### 5. 04 · 依据回溯（对比 [04-answer-evidence-v2.png](../design/interactions/04-answer-evidence-v2.png)）

- **对应源码**：[WorkspaceDrawer.swift](../Sources/MeetingScribe/Views/WorkspaceDrawer.swift)、[MinutesPane.swift](../Sources/MeetingScribe/Views/MinutesPane.swift)
- **已还原**：`查看依据`、双 Tab（`知识库资料`/`会议原话`）、文件夹面包屑 + 右侧页码胶囊、原文内浅青绿逐字高亮、`关联的会议原话` 卡片（含波形与 `定位转录`）、`秘书解读` 杏色小秘书卡片、底部 `其他相关依据` 条及 `← 返回建议` / `× 这条依据不相关` 双按钮。
- **差异**：
  1. **左侧栏没有切换为“当前会议（摘要+问题+下一步建议）”视图**：设计图点击依据后，左侧变成包含 `实时摘要`、`会议问题`、`下一步建议` 的窄栏，右侧占主视觉展示 `查看依据`；代码中 `EvidencePanel` 直接作为带遮罩的右侧抽屉盖在原页面上，且没有 `实时摘要`/`下一步建议` 这两块 UI。
  2. **原文卡片顶部多出说明文字**：`EvidencePanel` 多了一行 `支持原文 · 浅青绿部分为逐字匹配`（或 `完整原文 · 未找到逐字匹配`），设计图原文卡片第一行直接就是文档小节标题与正文。

### 6. 05 · 纪要修订（对比 [05-minutes-editing.png](../design/interactions/05-minutes-editing.png)）

- **对应源码**：[MinutesPane.swift](../Sources/MeetingScribe/Views/MinutesPane.swift)、[WorkspaceDrawer.swift](../Sources/MeetingScribe/Views/WorkspaceDrawer.swift)
- **已还原**：共识条目的青绿描边行内编辑框 + 内部右侧 `我的修改` 胶囊 + `✓ 保存修改` / `取消`；右侧 `✦ 新内容待合并` 小秘书提示 + `原记录`/`新增信息` 对比框 + `采用更新` / `暂不合并` + `查看原话 >` + 波形播放 + `修订记录`。
- **差异**：
  1. **当前会议的“待办事项”不支持行内修改负责人和截止时间**：设计图在实时纪要卡片内，每行待办右侧直接提供 `[👤 陈宇 v]` 和 `[📅 待确认 v]` 下拉框；代码的 `MinutesPane.actionSection` 只有静态徽标，必须点 `编辑` 打开弹窗 `NoteEditor` 才能修改（该行内控件目前只做在了归档页 `HistoryWorkspace` 中）。
  2. **“新内容待合并”入口形态不同**：设计图是直接占据右侧秘书栏（并列呈现，无遮罩、无关闭叉号），底部带一行独立白卡入口 `修订记录 >`；代码通过点击纪要行上的橙色胶囊弹出 `NoteMergePanel` 抽屉，且内部把操作按钮包在 `待办更新建议` 卡片内、把 `查看原话` 又单包一层卡片。
  3. **行内编辑多出“详细修订…”链接，且不能直接点击文字进入编辑**。

### 7. 06 · 会后归档（对比 [06-meeting-archive.png](../design/interactions/06-meeting-archive.png)）

- **对应源码**：[HistoryWorkspace.swift](../Sources/MeetingScribe/Views/HistoryWorkspace.swift)
- **已还原**：大标题 + 日期/时长/发言人数/`录音已结束` 元信息行、右上角 `导出 v`（Markdown / PDF）与 `保存归档`、3 个标签页、`主要结论` / `未决问题` 带 `▶ 查看原话 ↗` 胶囊、`行动项` 表格（含行内勾选、人名下拉、截止日期选择、状态胶囊）、`✦ 归档前确认` 3 项状态清单、`将已确认纪要加入知识库` 开关与说明。
- **差异**：
  1. **多出整整一列 248pt 宽的浅色列表栏（最显著布局差异）**：设计图只有**两栏**（`搜索会议` 和会议列表直接放在最左深色侧栏里）；代码拆出了单独的 `listColumn`，挤占了右侧总结与表格的横向空间。
  2. **底部音频条只播第一段语音，并非整场回听**：`audioFooterBar` 实际调用 `record.utterances.first` 播放第一句并计算进度条，只有总时长文字拼了整场时长。
  3. **右上角多出两个按钮**：在 `导出 v` 和 `保存归档` 之间多出 `在工作区审阅` 和 `更多 ...` 菜单。
  4. **页签与右侧选择器样式**：`逐字稿与录音` 后面多拼接了 `（X）` 计数；右侧 `归档到` 拆成了标题 + 原生 macOS `Picker`（设计图是自定义单行胶囊卡片 `归档到 · 产品项目 v`）。

### 8. 角色与动效（对比 [secretary-motion-v1.png](../design/prototypes/secretary-motion-v1.png)）

- **对应源码**：[SecretaryCompanion.swift](../Sources/MeetingScribe/Views/SecretaryCompanion.swift)
- **已还原**：4 组对应状态（`resting`/`listening` 3.2s、`organizing` 1.4s、`noticing` 0.9s、`ready` 1.2s）、精准眨眼遮罩（`ClosedSecretaryEyes`）、响应系统“减少动态效果”。
- **差异**：动效伴随装饰图标（如声波弧线、列表完成圆标、问号/灯泡气泡）是用 SF Symbols 和矩形色块近似绘制的，且 `listening` 状态用了 3 条杏色斜线而非设计图中的青绿色声波弧线。

---

## 优先对齐建议

1. **去掉 `HistoryWorkspace` 重复的 248pt 浅色列表栏**，把 `搜索会议` 和列表高亮收回左侧深色侧栏（还原 06 两栏比例）。
2. **精简冗余控件与常驻微按钮**：移除顶栏右侧按钮、侧栏 `新建会议`、录制页纪要区每条上的常驻 `依据/编辑` 按钮、`AssistantFeed` 顶部控制栏与卡片多余的 `忽略` 行。
3. **补齐关键缺失交互**：
   - 主界面录制中补上 `新增` 提示条，并给 `MinutesPane` 的待办行加上行内负责人/截止时间选择器；
   - 声纹关联的联系人行补齐 `试听已存声纹` 播放按钮，应用范围改回垂直排列；
   - 06 底部音频条改为整场录音进度播放，而非仅绑定 `utterances.first`。
4. **统一“非遮罩侧栏替换”转场**：将声纹关联、查看依据、待合并更新从半透黑遮罩浮层抽屉调整为无遮罩的左右工作区联动布局（尤其 04 左侧切换为摘要+建议视图、02 左侧展示完整转录列表）。
