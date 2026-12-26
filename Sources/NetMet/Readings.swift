import Foundation
import NetMetCore

/// Everything measured in one refresh.
struct Readings {
    var history = RateHistory()
    /// Reads count as downloads and writes as uploads. Empty if there is no disk to measure.
    var diskHistory = RateHistory()
    var cpu: Double?
    var memory: MemoryUsage?
    var gpu: GPUReading?
    var temperatures = Temperatures()
    var power: PowerReading?
    var loads = LoadHistories()
}

struct LoadHistories {
    var cpu = LoadHistory()
    var memory = LoadHistory()
    var gpu = LoadHistory()
    var videoMemory = LoadHistory()
}

extension Readings {
    /// Adds the current loads to their histories.
    mutating func recordLoads() {
        loads.cpu.append(cpu)
        loads.memory.append(memory?.share)
        loads.gpu.append(gpu?.load)
        loads.videoMemory.append(gpu?.memory?.share)
    }

    /// The lines at the top of the menu. Values that this Mac does not report are left out.
    func details(temperatureUnit: TemperatureUnit) -> [String] {
        var lines: [String] = []
        func add(_ name: String, load: Double?, temperature: Double?) {
            var values: [String] = []
            if let load { values.append(PercentFormatter.string(load)) }
            if let temperature { values.append(TemperatureFormatter.string(temperature, unit: temperatureUnit)) }
            if !values.isEmpty { lines.append("\(name): " + values.joined(separator: ", ")) }
        }
        func size(_ bytes: UInt64) -> String {
            ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .memory)
        }

        add("CPU", load: cpu, temperature: temperatures.cpu)
        if let memory { lines.append("RAM: \(size(memory.used)) von \(size(memory.total))") }
        add("GPU", load: gpu?.load, temperature: temperatures.gpu)
        if let shared = gpu?.memory { lines.append("VRAM: \(size(shared.used)) von \(size(shared.total)) gemeinsamem Speicher") }
        if !diskHistory.rates.isEmpty {
            let read = diskHistory.text(\.download, unit: .bytes)
            let written = diskHistory.text(\.upload, unit: .bytes)
            lines.append("Festplatte: liest \(read), schreibt \(written)")
        }

        guard let power else { return lines + ["Strom: auf diesem Mac nicht messbar"] }
        if let system = power.system {
            lines.append("Verbrauch: \(WattFormatter.string(system))")
        }
        if power.isConnected {
            let input = power.input.map { WattFormatter.string($0) } ?? "angeschlossen"
            lines.append("Netzteil: \(input)" + (power.adapterRating.map { " von maximal \($0) W" } ?? ""))
        }
        if let battery = power.battery {
            lines.append(battery > 0.05 ? "Akku lädt mit \(WattFormatter.string(battery))"
                : battery < -0.05 ? "Akku gibt \(WattFormatter.string(-battery)) ab" : "Akku lädt nicht")
        }
        return lines
    }
}

extension RateHistory {
    /// The newest rate. Its unit fits the recent ones too.
    func text(_ value: (Rate) -> Double, unit: RateUnit) -> String {
        RateFormatter.string(value(rates.last ?? .zero), peak: recentPeak(value), unit: unit)
    }

    func text(_ value: (Rate) -> Double, unit: BandwidthUnit) -> String {
        RateFormatter.string(value(rates.last ?? .zero), peak: recentPeak(value), unit: unit.unit, step: unit.step)
    }
}
