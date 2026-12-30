import Foundation

/// 单个 Command 键“快速双击”状态机：
/// 只有干净地按下并松开（期间没有配合其他按键）才计为一次点击；两次点击间隔不超过 `maxInterval` 时触发一次。
public struct CommandDoubleTapState {
    public let maxInterval: TimeInterval
    public private(set) var lastCleanReleaseTime: Date?

    public init(maxInterval: TimeInterval = 0.35) {
        self.maxInterval = maxInterval
    }

    /// 记录一次干净松开，返回是否应触发双击动作。
    public mutating func registerCleanRelease(at time: Date) -> Bool {
        if let last = lastCleanReleaseTime {
            let delta = time.timeIntervalSince(last)
            if delta >= 0, delta <= maxInterval {
                lastCleanReleaseTime = nil
                return true
            }
        }
        lastCleanReleaseTime = time
        return false
    }

    public mutating func reset() {
        lastCleanReleaseTime = nil
    }
}
