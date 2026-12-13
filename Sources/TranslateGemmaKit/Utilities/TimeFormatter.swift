import Foundation

public enum TimeFormatter {
    public static func formatETA(_ time: TimeInterval?) -> String {
        guard let t = time, t >= 0, t.isFinite, t < 3.6e11 else { return "--:--" }
        let total = Int(t)
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}
