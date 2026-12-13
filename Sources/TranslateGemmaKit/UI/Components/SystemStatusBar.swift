import SwiftUI

public struct SystemStatusBar: View {
    @Environment(SystemMonitor.self) private var systemMonitor
    public init() {}

    private func formatGB(_ bytes: Double) -> String { String(format: "%.1f GB", bytes / 1_073_741_824) }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            StatusRow(icon: "cpu", label: "CPU", value: systemMonitor.cpuUsage, color: .blue)
            StatusRow(icon: "memorychip", label: "MEM", value: systemMonitor.ramTotal > 0 ? systemMonitor.ramUsed / systemMonitor.ramTotal : 0, color: .purple,
                      subDetail: "\(formatGB(systemMonitor.ramUsed)) / \(formatGB(systemMonitor.ramTotal))")
            StatusRow(icon: "square.stack.3d.up", label: "GPU", value: systemMonitor.gpuUsage, color: .teal)
        }
        .padding(.horizontal, 12).padding(.vertical, 10).frame(width: 230)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.ultraThinMaterial.opacity(0.95))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(.white.opacity(0.2), lineWidth: 0.5)))
        .shadow(color: .black.opacity(0.15), radius: 8, y: 4)
    }
}

struct StatusRow: View {
    let icon: String, label: String, value: Double, color: Color
    var subDetail: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 0) {
                HStack(spacing: 5) {
                    Image(systemName: icon).font(.system(size: 8, weight: .bold)).foregroundColor(color.opacity(0.9)).frame(width: 10)
                    Text(label).font(.system(size: 9, weight: .bold, design: .rounded)).foregroundColor(.secondary)
                }.frame(width: 40, alignment: .leading)
                Spacer()
                if let s = subDetail {
                    Text(s).font(.system(size: 8, weight: .medium, design: .monospaced)).foregroundColor(.secondary.opacity(0.8)).fixedSize(horizontal: true, vertical: false)
                }
                Spacer()
                Text(String(format: "%.0f%%", value * 100)).font(.system(size: 9, weight: .bold, design: .monospaced)).foregroundColor(.primary).frame(width: 30, alignment: .trailing)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.15)).overlay(Capsule().stroke(.white.opacity(0.1), lineWidth: 0.5))
                    Capsule().fill(LinearGradient(colors: [color, color.opacity(0.8)], startPoint: .leading, endPoint: .trailing))
                        .frame(width: max(0, min(geo.size.width, geo.size.width * CGFloat(value))))
                        .shadow(color: color.opacity(0.3), radius: 2)
                }
            }.frame(height: 2.5)
        }
    }
}
