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
    /// Empty if this Mac has none.
    var fans: [Fan] = []
    /// The places stay the same while NetMet runs, see `DriveHealthReader`.
    var drives: [DriveHealth] = []
    var loads = LoadHistories()
}

struct LoadHistories {
    var cpu = LoadHistory()
    var memory = LoadHistory()
    var gpu = LoadHistory()
    var videoMemory = LoadHistory()
    /// The most recent speeds of every fan by its ID, oldest first.
    var fans: [String: [Double]] = [:]
}

extension Readings {
    /// Adds the current loads to their histories.
    mutating func recordLoads() {
        loads.cpu.append(cpu)
        loads.memory.append(memory?.share)
        loads.gpu.append(gpu?.load)
        loads.videoMemory.append(gpu?.memory?.share)
        for fan in fans {
            guard let rpm = fan.rpm else { continue }
            loads.fans[fan.id] = Array(((loads.fans[fan.id] ?? []) + [rpm]).suffix(RateHistory.capacity))
        }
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
