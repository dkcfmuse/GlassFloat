import Darwin
import Foundation
import Network
import UIKit

// MARK: - 设置项

struct DisplayItem {
    let key: String
    let title: String
    let defaultOn: Bool
}

enum Settings {
    static let items: [DisplayItem] = [
        .init(key: "fps", title: "帧率 FPS（右侧大字）", defaultOn: true),
        .init(key: "time", title: "时间（右侧大字）", defaultOn: true),
        .init(key: "date", title: "日期星期（右侧大字）", defaultOn: true),
        .init(key: "temp", title: "温度 / 热状态", defaultOn: true),
        .init(key: "netDown", title: "流量下行", defaultOn: true),
        .init(key: "netUp", title: "流量上行", defaultOn: true),
        .init(key: "memory", title: "内存占用", defaultOn: true),
        .init(key: "cpu", title: "CPU 占用率", defaultOn: false),
        .init(key: "battery", title: "电池电量 / 充电", defaultOn: false),
        .init(key: "network", title: "网络类型", defaultOn: false),
        .init(key: "storage", title: "存储剩余空间", defaultOn: false),
        .init(key: "uptime", title: "系统运行时间", defaultOn: false),
        .init(key: "brightness", title: "屏幕亮度", defaultOn: false),
        .init(key: "memPressure", title: "内存压力等级", defaultOn: false),
        .init(key: "threads", title: "App 线程数", defaultOn: false),
    ]
    static let changedNotification = Notification.Name("GFSettingsChanged")

    static func enabled(_ key: String) -> Bool {
        let saved = UserDefaults.standard.dictionary(forKey: "GFVisibleItems") as? [String: Bool]
        if let v = saved?[key] { return v }
        return items.first { $0.key == key }?.defaultOn ?? false
    }

    static func setEnabled(_ key: String, _ on: Bool) {
        var saved = (UserDefaults.standard.dictionary(forKey: "GFVisibleItems") as? [String: Bool]) ?? [:]
        saved[key] = on
        UserDefaults.standard.set(saved, forKey: "GFVisibleItems")
        NotificationCenter.default.post(name: changedNotification, object: nil)
    }

    static var glassOpacity: Double {
        get {
            if let v = UserDefaults.standard.object(forKey: "GFGlassOpacity") as? Double {
                return min(1, max(0, v))
            }
            return 0.25
        }
        set {
            UserDefaults.standard.set(min(1, max(0, newValue)), forKey: "GFGlassOpacity")
            NotificationCenter.default.post(name: changedNotification, object: nil)
        }
    }
}

func formatRate(_ bytesPerSec: Double) -> String {
    if bytesPerSec < 1024 { return String(format: "%.0f B/s", bytesPerSec) }
    if bytesPerSec < 1024 * 1024 { return String(format: "%.1f KB/s", bytesPerSec / 1024) }
    return String(format: "%.2f MB/s", bytesPerSec / 1_048_576)
}

// MARK: - 指标采集（移植自 1.3 版 main.m）

final class Metrics {
    var fps: Double = 0
    var wifiDown = 0.0, wifiUp = 0.0, cellDown = 0.0, cellUp = 0.0
    var memUsedGB = 0.0, memTotalGB = 0.0, memPercent = 0.0
    var tempText: String?
    var thermalText = "正常"
    var batteryLevel: Float = -1
    var cpuPercent = 0.0
    var batteryText = "--"
    var networkText = "检测中"
    var storageText = "--"
    var uptimeText = "--"
    var memPressureText = "正常"
    var threadCount = 0

    var downRate: Double { wifiDown + cellDown }
    var upRate: Double { wifiUp + cellUp }

    private var lastWifiIn: UInt64 = 0, lastWifiOut: UInt64 = 0
    private var lastCellIn: UInt64 = 0, lastCellOut: UInt64 = 0
    private var lastSample: TimeInterval = 0
    private var hasLast = false
    private var prevCpu: processor_cpu_load_info_t?
    private var prevCpuCount: natural_t = 0
    private let pathMonitor = NWPathMonitor()
    private var pressureSource: DispatchSourceMemoryPressure?
    private var pressureLevel = "正常"

    init() {
        UIDevice.current.isBatteryMonitoringEnabled = true
        pathMonitor.pathUpdateHandler = { [weak self] path in
            let t: String
            if path.status != .satisfied { t = "无网络" }
            else if path.usesInterfaceType(.wifi) { t = "Wi-Fi" }
            else if path.usesInterfaceType(.cellular) { t = "蜂窝" }
            else if path.usesInterfaceType(.wiredEthernet) { t = "有线" }
            else { t = "其他" }
            DispatchQueue.main.async { self?.networkText = t }
        }
        pathMonitor.start(queue: .global(qos: .utility))

        let src = DispatchSource.makeMemoryPressureSource(
            eventMask: [.normal, .warning, .critical], queue: .main)
        src.setEventHandler { [weak self] in
            guard let self else { return }
            let v = src.data
            self.pressureLevel = v.contains(.critical) ? "严重"
                : v.contains(.warning) ? "警告" : "正常"
        }
        src.resume()
        pressureSource = src
    }

    private func readCounters() -> (UInt64, UInt64, UInt64, UInt64) {
        var wifiIn: UInt64 = 0, wifiOut: UInt64 = 0, cellIn: UInt64 = 0, cellOut: UInt64 = 0
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return (0, 0, 0, 0) }
        defer { freeifaddrs(list) }
        var p: UnsafeMutablePointer<ifaddrs>? = first
        while let cur = p {
            defer { p = cur.pointee.ifa_next }
            guard let addr = cur.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_LINK),
                  let data = cur.pointee.ifa_data else { continue }
            let d = data.assumingMemoryBound(to: if_data.self).pointee
            let name = String(cString: cur.pointee.ifa_name)
            if name.hasPrefix("en") {
                wifiIn += UInt64(d.ifi_ibytes); wifiOut += UInt64(d.ifi_obytes)
            } else if name.hasPrefix("pdp_ip") {
                cellIn += UInt64(d.ifi_ibytes); cellOut += UInt64(d.ifi_obytes)
            }
        }
        return (wifiIn, wifiOut, cellIn, cellOut)
    }

    func sample() {
        let (wi, wo, ci, co) = readCounters()
        let now = Date.timeIntervalSinceReferenceDate
        if hasLast, now > lastSample {
            let dt = now - lastSample
            wifiDown = wi >= lastWifiIn ? Double(wi - lastWifiIn) / dt : 0
            wifiUp = wo >= lastWifiOut ? Double(wo - lastWifiOut) / dt : 0
            cellDown = ci >= lastCellIn ? Double(ci - lastCellIn) / dt : 0
            cellUp = co >= lastCellOut ? Double(co - lastCellOut) / dt : 0
        }
        lastWifiIn = wi; lastWifiOut = wo; lastCellIn = ci; lastCellOut = co
        lastSample = now; hasLast = true

        // 内存
        var vm = vm_statistics64()
        var count = mach_msg_type_number_t(
            MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let total = ProcessInfo.processInfo.physicalMemory
        let kr = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        if kr == KERN_SUCCESS {
            let page = UInt64(vm_page_size)
            let used = (UInt64(vm.active_count) + UInt64(vm.wire_count)
                + UInt64(vm.compressor_page_count)) * page
            memUsedGB = Double(used) / 1_073_741_824
            memTotalGB = Double(total) / 1_073_741_824
            memPercent = total > 0 ? Double(used) / Double(total) * 100 : 0
        }

        batteryLevel = UIDevice.current.batteryLevel
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: thermalText = "正常"
        case .fair: thermalText = "微热"
        case .serious: thermalText = "发热"
        case .critical: thermalText = "过热"
        @unknown default: thermalText = "未知"
        }
        tempText = batteryTemperatureText()

        // CPU
        var cpuCount: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        if host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO,
                               &cpuCount, &info, &infoCount) == KERN_SUCCESS, let info {
            let cur = info.withMemoryRebound(to: processor_cpu_load_info_data_t.self,
                                             capacity: Int(cpuCount)) { $0 }
            if let prev = prevCpu, prevCpuCount == cpuCount {
                var busy = 0.0, tot = 0.0
                for i in 0..<Int(cpuCount) {
                    let c = cur[i].cpu_ticks, p = prev[i].cpu_ticks
                    let ticks: [(UInt32, UInt32)] = [
                        (c.0, p.0), (c.1, p.1), (c.2, p.2), (c.3, p.3)]
                    for (j, pair) in ticks.enumerated() {
                        let d = Double(pair.0 &- pair.1)
                        tot += d
                        if j != Int(CPU_STATE_IDLE) { busy += d }
                    }
                }
                if tot > 0 { cpuPercent = busy / tot * 100 }
            }
            if let prev = prevCpu {
                vm_deallocate(mach_task_self_, unsafeBitCast(prev, to: vm_address_t.self),
                              vm_size_t(MemoryLayout<processor_cpu_load_info_data_t>.size
                                        * Int(prevCpuCount)))
            }
            prevCpu = cur
            prevCpuCount = cpuCount
        }

        let pct = batteryLevel >= 0 ? Int((batteryLevel * 100).rounded()) : -1
        let state: String
        switch UIDevice.current.batteryState {
        case .charging: state = "充电中"
        case .full: state = "已充满"
        case .unplugged: state = "未充电"
        default: state = ""
        }
        batteryText = pct >= 0 ? "\(pct)% \(state)" : "--"

        if let vals = try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(
            forKeys: [.volumeAvailableCapacityForImportantUsageKey,
                      .volumeTotalCapacityKey]),
           let free = vals.volumeAvailableCapacityForImportantUsage,
           let cap = vals.volumeTotalCapacity, cap > 0 {
            storageText = String(format: "剩 %.1f/%.0f GB",
                                 Double(free) / 1_073_741_824,
                                 Double(cap) / 1_073_741_824)
        }

        let up = Int(ProcessInfo.processInfo.systemUptime)
        let d = up / 86400, h = (up % 86400) / 3600, mi = (up % 3600) / 60
        uptimeText = d > 0 ? "\(d)天\(h)时\(mi)分" : "\(h)时\(mi)分"
        memPressureText = pressureLevel

        var threads: thread_act_array_t?
        var n: mach_msg_type_number_t = 0
        if task_threads(mach_task_self_, &threads, &n) == KERN_SUCCESS, let threads {
            threadCount = Int(n)
            for i in 0..<Int(n) { mach_port_deallocate(mach_task_self_, threads[i]) }
            vm_deallocate(mach_task_self_, unsafeBitCast(threads, to: vm_address_t.self),
                          vm_size_t(MemoryLayout<thread_t>.size * Int(n)))
        }
    }

    /// 电池温度（私有 IOKit 接口，动态查找，取不到降级为热状态+电量）
    private func batteryTemperatureText() -> String? {
        guard let handle = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit",
                                  RTLD_LAZY) else { return nil }
        typealias CopyInfo = @convention(c) () -> CFTypeRef?
        typealias CopyList = @convention(c) (CFTypeRef?) -> CFArray?
        typealias GetDesc = @convention(c) (CFTypeRef?, CFTypeRef?) -> CFDictionary?
        guard let s1 = dlsym(handle, "IOPSCopyPowerSourcesInfo"),
              let s2 = dlsym(handle, "IOPSCopyPowerSourcesList"),
              let s3 = dlsym(handle, "IOPSGetPowerSourceDescription") else { return nil }
        let copyInfo = unsafeBitCast(s1, to: CopyInfo.self)
        let copyList = unsafeBitCast(s2, to: CopyList.self)
        let getDesc = unsafeBitCast(s3, to: GetDesc.self)
        guard let blob = copyInfo(), let list = copyList(blob),
              CFArrayGetCount(list) > 0,
              let rawSource = CFArrayGetValueAtIndex(list, 0) else { return nil }
        let source = Unmanaged<CFTypeRef>.fromOpaque(rawSource).takeUnretainedValue()
        guard let desc = getDesc(blob, source) else { return nil }
        let dict = desc as NSDictionary
        guard let t = dict["Temperature"] as? NSNumber else { return nil }
        var v = t.doubleValue
        if v > 1000 { v /= 100 }
        guard v > 0, v < 80 else { return nil }
        return String(format: "%.1f°C", v)
    }

    var tempDisplay: String {
        if let t = tempText, !t.isEmpty { return t }
        let pct = batteryLevel >= 0 ? Int((batteryLevel * 100).rounded()) : -1
        return pct >= 0 ? "\(thermalText) · 电量\(pct)%" : thermalText
    }
}
