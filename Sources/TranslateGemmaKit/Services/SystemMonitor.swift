import Foundation
import IOKit
import Darwin
import Observation

@Observable
public class SystemMonitor {
    public var cpuUsage: Double = 0
    public var ramUsed: Double = 0
    public var ramTotal: Double = 0
    public var gpuUsage: Double = 0
    private var timer: Timer?
    private var previousCpuLoadInfo = host_cpu_load_info()

    public init() { fetchRamTotal(); startMonitoring() }
    public func startMonitoring() {
        timer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in self?.updateStats() }
        updateStats()
    }
    public func stopMonitoring() { timer?.invalidate(); timer = nil }
    private func updateStats() { updateCpuUsage(); updateRamUsage(); updateGpuUsage() }

    private func fetchRamTotal() {
        var stats = host_basic_info(), count = mach_msg_type_number_t(MemoryLayout<host_basic_info_data_t>.size / MemoryLayout<integer_t>.size)
        let kerr = withUnsafeMutablePointer(to: &stats) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_info(mach_host_self(), HOST_BASIC_INFO, $0, &count) } }
        if kerr == KERN_SUCCESS { ramTotal = Double(stats.max_mem) }
    }

    private func updateCpuUsage() {
        var info = host_cpu_load_info(), size = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let res = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(size)) { host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &size) } }
        guard res == KERN_SUCCESS else { return }
        let u = Double(info.cpu_ticks.0 &- previousCpuLoadInfo.cpu_ticks.0), s = Double(info.cpu_ticks.1 &- previousCpuLoadInfo.cpu_ticks.1)
        let i = Double(info.cpu_ticks.2 &- previousCpuLoadInfo.cpu_ticks.2), n = Double(info.cpu_ticks.3 &- previousCpuLoadInfo.cpu_ticks.3)
        let total = s + u + n + i
        if total > 0 { cpuUsage = min(1, max(0, (s + u + n) / total)) }
        previousCpuLoadInfo = info
    }

    private func updateRamUsage() {
        var s = vm_statistics64(), count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let res = withUnsafeMutablePointer(to: &s) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count) } }
        guard res == KERN_SUCCESS else { return }
        let used = (Double(s.active_count) + Double(s.inactive_count) + Double(s.speculative_count) + Double(s.wire_count) + Double(s.compressor_page_count) - Double(s.purgeable_count) - Double(s.external_page_count)) * Double(vm_page_size)
        ramUsed = ramTotal > 0 ? min(ramTotal, max(0, used)) : max(0, used)
    }

    private func updateGpuUsage() {
        let entry = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOAccelerator"))
        guard entry != 0 else { return }; defer { IOObjectRelease(entry) }
        var props: Unmanaged<CFMutableDictionary>?
        if IORegistryEntryCreateCFProperties(entry, &props, kCFAllocatorDefault, 0) == kIOReturnSuccess,
           let dict = props?.takeRetainedValue() as? [String: Any],
           let stats = dict["PerformanceStatistics"] as? [String: Any],
           let val = stats["Device Utilization %"] as? Int ?? stats["GPU Activity(%)"] as? Int {
            gpuUsage = Double(min(100, max(0, val))) / 100.0
        }
    }
}
