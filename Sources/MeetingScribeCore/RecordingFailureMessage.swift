import Foundation

/// Converts known model-loading failures into an actionable message for the
/// meeting preparation screen. The original low-level error is intentionally
/// not shown when it is an implementation detail such as a cancellation
/// suffix, but unknown failures are preserved for diagnosis.
public enum RecordingFailureMessage {
    public static func userFacing(_ raw: String) -> String {
        let normalized = raw.lowercased()
        if normalized.contains("model not found") || normalized.contains("repo name") {
            return "本地转录模型未找到。请在设置中检查模型名称和本地模型目录，准备完成后再重试。"
        }
        if normalized.contains("model files") && normalized.contains("not") {
            return "本地转录模型文件不可用。请在设置中重新选择或准备模型后再重试。"
        }
        if normalized.contains("cancellationerror") || normalized == "cancelled" {
            return "准备已取消。可以检查设置后重新开始会议。"
        }
        return raw
    }
}
