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
