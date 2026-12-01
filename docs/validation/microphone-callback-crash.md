# 麦克风回调线程崩溃：诊断与修复

2026-12-01。用户提供的正式版崩溃报告指向 `NativeAudioCapture.startMicrophone` 的音频 tap 闭包；正式可执行文件 UUID 与报告相符。报告未复制到仓库，避免保存设备及崩溃标识等无关信息。

## 可复现反馈

- 栈为 `RealtimeMessenger.mServiceQueue → AVAudioNodeTap::TapMessage::RealtimeMessenger_Perform → Swift executor check → _dispatch_assert_queue_fail`，异常 SIGTRAP。
- 简单返回一个闭包的合成调用未复现，不能作为红灯。受限环境第一次离线引擎因系统音频服务不可用抛出 `comp != nullptr`，也不是本次红灯。
- 在系统服务可用的环境，用纯软件 AVAudioSourceNode、offline AVAudioEngine 和后台 render 复现。源节点生成固定内存样本，不打开输入设备、不播放声音。先将生成节点声明为 @Sendable，排除它自己的同类异常；保留未标注的 tap 后，稳定 SIGTRAP，系统报告同样是 RealtimeMessenger.mServiceQueue 和 tap 闭包的 executor check。这是与用户报告匹配的红灯。
- 只给 tap 增加 @Sendable，原反馈循环退出 0，七次收到 1600 帧，完成软件音频处理。没有关闭运行时安全检查，也没有把音频回调搬到主线程。

## 生产修正

当前 SDK 的 AVAudioNodeTapBlock 没有 Sendable 标注；在 MainActor 方法内传入的闭包会继承隔离，AVFAudio 从音频线程调用便触发运行时检查。生产 installTap 闭包显式标为 @Sendable，仅捕获已有带锁的 converter 与 sink；编译器继续检查捕获安全性。

依据：[Swift 官方渐进迁移说明](https://www.swift.org/migration/documentation/swift-6-concurrency-migration-guide/incrementaladoption/) 和本机锁定 SDK 的 AVAudioNode.h。AVAudioConverterInputBlock 已由 SDK 标注 NS_SWIFT_SENDABLE，转换器本身不在 MainActor 上；设备通知通过显式 MainActor Task 更新资源。

## 验证边界

- 完整 123 项核心回归通过，生产原生适配器编译通过。
- `sh scripts/check-audio-callback.sh` 是保留的系统 API 兼容性诊断，用绿色的相同回调模式检查 Swift/AVFAudio 行为；它不是调用完整 NativeAudioCapture 的回归测试，不计入核心测试数量。
- 六个已确认行为边界中的核心录制替身不会经过原生 tap；不得把这 123 项通过说成真实麦克风已经通过。原生准备/录制路径的正确回归仍需通过实际应用验证，首次 QA 录音授权问题尚待答复。
- 正式版已崩溃退出，打包修复后仍会在替换前检查进程。运行中的正式包不能覆盖；不会自动开始录音。


修复版交付：在再次确认正式进程不运行后替换正式应用包，签名验证通过，新 UUID `D6F6CE39-9ECF-3BA2-8CAD-D6B9422F02EA`。原包保存在本机临时备份，未改动会议数据。通过原生界面重新打开正式版，确认显示会议准备页、设备选择及“开始会议”，没有自动启动采集。随后 Release 复核运行中；完成状态以构建日志为准。独立 QA 包仍是修复前的 123 版，下一次使用前需在关闭状态重新打包。

最终复核：修复后 Release 构建退出 0；仓库中的软件回调检查脚本再次退出 0并收到帧。两项均未访问真实输入设备，正式应用停留在准备页。
