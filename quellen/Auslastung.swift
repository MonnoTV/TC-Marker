import Foundation
import IOKit

/// CPU, GPU und Speicher vom ganzen Rechner in Prozent, dazu der Anteil dieser App an der CPU
final class Auslastung {
    private var alt: (belegt: UInt64, alles: UInt64)?, appAlt: (cpu: Double, wann: Double)?
    private let host = mach_host_self()
    private func cpu() -> Double? {
        var i = host_cpu_load_info(), n = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / 4)
        guard withUnsafeMutablePointer(to: &i, { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { host_statistics(host, HOST_CPU_LOAD_INFO, $0, &n) } }) == KERN_SUCCESS else { return nil }
        let t = i.cpu_ticks, b = UInt64(t.0) + UInt64(t.1) + UInt64(t.3), a = b + UInt64(t.2); defer { alt = (b, a) }
        guard let v = alt, a > v.alles, b >= v.belegt else { return nil }; return Double(b - v.belegt) / Double(a - v.alles) * 100 }
    private func ram() -> Double? {
        var i = vm_statistics64(), n = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / 4)
        guard withUnsafeMutablePointer(to: &i, { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { host_statistics64(host, HOST_VM_INFO64, $0, &n) } }) == KERN_SUCCESS else { return nil }
        // Wie «Belegter Speicher» in der Aktivitätsanzeige: Programme, reserviert, komprimiert. Der Dateicache zählt nicht
        let s = Double(max(0, Int64(i.internal_page_count) - Int64(i.purgeable_count))) + Double(i.wire_count) + Double(i.compressor_page_count); return min(100, s * Double(vm_kernel_page_size) / Double(ProcessInfo.processInfo.physicalMemory) * 100) }
    private func gpu() -> Double? {
        var it: io_iterator_t = 0; guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &it) == KERN_SUCCESS else { return nil }; defer { IOObjectRelease(it) }
        var m: Double?; while case let s = IOIteratorNext(it), s != 0 { defer { IOObjectRelease(s) }
            if let p = IORegistryEntryCreateCFProperty(s, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any], let v = (p["Device Utilization %"] ?? p["GPU Activity(%)"]) as? NSNumber { m = max(m ?? 0, v.doubleValue) } }
        return m }
    private func eigene() -> Double? {
        var r = rusage(); getrusage(RUSAGE_SELF, &r); let c = Double(r.ru_utime.tv_sec + r.ru_stime.tv_sec) + Double(r.ru_utime.tv_usec + r.ru_stime.tv_usec) / 1e6, w = ProcessInfo.processInfo.systemUptime; defer { appAlt = (c, w) }
        guard let a = appAlt, w > a.wann else { return nil }; return (c - a.cpu) / (w - a.wann) * 100 / Double(ProcessInfo.processInfo.activeProcessorCount) }
    func stand() -> [String: Any] { var d: [String: Any] = [:]; if let v = cpu() { d["cpu"] = v }; if let v = gpu() { d["gpu"] = v }; if let v = ram() { d["ram"] = v }; if let v = eigene() { d["app"] = v }; return d }
}
