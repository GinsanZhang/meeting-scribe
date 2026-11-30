# 个人数字秘书：产品与交互设计

本目录保存产品意向图、角色动效关键帧，以及第一阶段的关键交互界面。全部为静态设计稿，图中内容为演示数据，不表示相关功能已实现。图片由内置 imagegen 生成。

当前方向：秘书自主记录和整理会议、识别问题、准备答案、提供建议与追问；用户决定是否发言。后续第二阶段再扩展为真实参会。

功能范围和行为以 [产品需求文档](../docs/requirements.md) 为准；[验收场景](../docs/acceptance-scenarios.md) 用于后续验证。生图中的示例数据和具体控件不单独构成已确认需求。

## 产品意向图

最新主界面包含常驻实时纪要、自主建议、问题识别、知识库依据、建议追问和每段发言的语音回听。

![产品主界面：第三版](prototypes/meeting-secretary-v3.png)

[第三版提示词与逐段回听交互](prototypes/meeting-secretary-v3-prompt.md)

## 关键交互索引

| 编号 | 界面 | 核心操作 |
|---|---|---|
| 01 | [会前准备](interactions/01-meeting-setup.png) | 选择模式和音源、关联资料、开启自主辅助、开始会议 |
| 02 | [声纹关联](interactions/02-voiceprint-linking.png) | 试听片段、选择联系人、确认应用范围、选择是否记住声纹 |
| 03 | [知识库](interactions/03-knowledge-base.png) | 导入资料、查看处理状态、失败重试、选择会议可引用的资料 |
| 04 | [依据回溯](interactions/04-answer-evidence-v2.png) | 查看引用原文、核对页码、回听会议原话、反馈依据不相关 |
| 05 | [纪要修订](interactions/05-minutes-editing.png) | 修改纪要与待办、查看新增信息、决定是否采用更新 |
| 06 | [会后归档](interactions/06-meeting-archive.png) | 确认结论与待办、保存到项目、选择加入知识库、导出 |

[流程与状态说明](interaction-flows.md) · [六张交互图生成提示词](interactions/prompts.md) · [依据图修订提示词](interactions/04-answer-evidence-v2-prompt.md)

### 01 · 会前准备

![会前准备与自主辅助](interactions/01-meeting-setup.png)

### 02 · 声纹关联

![声纹关联与片段试听](interactions/02-voiceprint-linking.png)

### 03 · 知识库

![知识库导入与会议关联](interactions/03-knowledge-base.png)

### 04 · 依据回溯

![建议依据回溯与原声核对](interactions/04-answer-evidence-v2.png)

### 05 · 纪要修订

![实时纪要修订与更新对照](interactions/05-minutes-editing.png)

### 06 · 会后归档

![会后归档与待办确认](interactions/06-meeting-archive.png)

## 角色与动效

沿用已认可的象牙白、杏色小秘书形象。四组动效：聆听、整理纪要、发现问题、答案就绪。下图为静态关键帧分镜；不是 GIF 或视频。

![小秘书动效关键帧](prototypes/secretary-motion-v1.png)

[动效触发、时长与提示词](prototypes/meeting-secretary-v2-prompts.md)

## 历史方案

- [第一版意向图](prototypes/meeting-secretary-v1.png)：早期私下问答方向。
- [第二版意向图](prototypes/meeting-secretary-v2.png)：强化自主总结、问题识别和主动建议。
- [第一版完整提示词](prototypes/meeting-secretary-v1-prompt.md)。

新增设计时保留已有版本，使用新的版本号；以最新主界面和本次交互图作为后续实现参考。
