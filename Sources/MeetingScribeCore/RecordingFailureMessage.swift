import Foundation

/// Converts known online transcription failures into an actionable message for the
/// meeting preparation screen. The original low-level error is intentionally
/// not shown when it is an implementation detail such as a cancellation
/// suffix, but unknown failures are preserved for diagnosis.
public enum RecordingFailureMessage {
    public static func userFacing(_ raw: String) -> String {
        let normalized = raw.lowercased()
        if normalized.contains("model not found") || normalized.contains("repo name") {
            return "在线转录服务未返回可用结果。请检查在线服务配置和网络后重试；已保存的录音仍可补转录。"
        }
        if normalized.contains("model files") && normalized.contains("not") {
            return "在线转录服务未返回完整结果。请检查服务配置后重试；原音仍保留。"
        }
        if normalized.contains("cancellationerror") || normalized == "cancelled" {
            return "准备已取消。可以检查设置后重新开始会议。"
        }
        return raw
    }
}
