import Foundation

enum CaptureError: Error, LocalizedError {
    case noDisplay, converterUnavailable, microphoneUnavailable

    var errorDescription: String? {
        switch self {
        case .noDisplay: "找不到可录制的显示器，可以选择仅录麦克风"
        case .converterUnavailable: "无法转换音频格式，请检查输入设备"
        case .microphoneUnavailable: "麦克风不可用，请在系统设置中允许麦克风访问或更换设备"
        }
    }
}
