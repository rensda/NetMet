import CHIDSensors
import CSMC
import Foundation
import IOKit

/// In °C. Nil means that this Mac does not report the value.
public struct Temperatures: Equatable {
    public var cpu: Double?
    public var gpu: Double?

    public init(cpu: Double? = nil, gpu: Double? = nil) {
        self.cpu = cpu
        self.gpu = gpu
    }
}

extension Temperatures {
    /// Averages the sensors of the CPU and those of the GPU. Unused sensors only report a few degrees.
    init(cpuSensors: [Double], gpuSensors: [Double]) {
        func average(_ values: [Double]) -> Double? {
            let plausible = values.filter { $0 > 10 && $0 <= 150 }
            return plausible.isEmpty ? nil : plausible.reduce(0, +) / Double(plausible.count)
        }
        self.init(cpu: average(cpuSensors), gpu: average(gpuSensors))
    }
}

/// Reads the temperatures inside the chip. Macs report none for the mainboard.
public final class TemperatureReader {
    private let smc = netmet_smc_open()
    /// The keys differ from chip to chip but never change on one Mac. Finding them takes about a tenth of a second.
    private(set) lazy var keys: (cpu: [String], gpu: [String]) = findKeys()

    public init() {}

    deinit {
        if smc != 0 { IOServiceClose(smc) }
    }

    public func read() -> Temperatures {
        // With macOS 13, the M1 has its sensors elsewhere.
        guard !keys.cpu.isEmpty else { return readInputDevices() }
        return Temperatures(cpuSensors: keys.cpu.compactMap(value), gpuSensors: keys.gpu.compactMap(value))
    }

    private func value(_ key: String) -> Double? {
        var value: Float = 0
        return netmet_smc_read_known_float(smc, key, &value) ? Double(value) : nil
    }

    private func findKeys() -> (cpu: [String], gpu: [String]) {
        var names: [String] = []
        netmet_smc_list_keys(smc) { name in
            if let name { names.append(String(cString: name)) }
        }
        func readable(_ isIncluded: (String) -> Bool) -> [String] {
            names.filter { name in
                var value: Float = 0
                return isIncluded(name) && netmet_smc_read_float(smc, name, &value)
            }
        }
        return (readable(Self.isCPUKey), readable(Self.isGPUKey))
    }

    // Apple does not document the keys. macmon (MIT license) found out which ones belong to what.

    static func isCPUKey(_ name: String) -> Bool {
        // "Ts…P" does not follow the load of the CPU.
        name.hasPrefix("Tp") || name.hasPrefix("Te") || (name.hasPrefix("Ts") && !name.hasSuffix("P"))
    }

    static func isGPUKey(_ name: String) -> Bool {
        name.hasPrefix("Tg")
    }

    private func readInputDevices() -> Temperatures {
        var cpu: [Double] = []
        var gpu: [Double] = []
        netmet_hid_read_temperatures { name, celsius in
            guard let name else { return }
            let sensor = String(cString: name)
            // Performance and efficiency cores.
            if sensor.hasPrefix("pACC MTR Temp Sensor") || sensor.hasPrefix("eACC MTR Temp Sensor") {
                cpu.append(celsius)
            } else if sensor.hasPrefix("GPU MTR Temp Sensor") {
                gpu.append(celsius)
            }
        }
        return Temperatures(cpuSensors: cpu, gpuSensors: gpu)
    }
}
