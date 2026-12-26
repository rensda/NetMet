import NetMetCore

/// Everything that the curves of the panel show from one refresh. Nil means that there was no value.
struct PanelSample: Equatable {
    /// In seconds, from a clock that also runs during sleep.
    var time: Double
    /// The refresh rate at that moment, in seconds.
    var interval = 1.0
    /// Nil while no adapter is switched on.
    var network: Rate?
    /// Reads count as downloads and writes as uploads.
    var disk: Rate?
    /// Shares from 0 to 1.
    var cpu: Double?
    var memory: Double?
    var gpu: Double?
    var videoMemory: Double?
    /// In °C.
    var cpuTemperature: Double?
    var gpuTemperature: Double?
    /// In watts.
    var power: Double?
}

/// The last 60 seconds. Apart from the histories of the menu bar, because those hold a fixed number of values.
struct PanelHistory: Equatable {
    static let seconds = 60.0
    /// Enough for the fastest refresh rate.
    static let capacity = 125

    /// Values that not every Mac reports.
    enum Extra { case cpuTemperature, gpu, gpuTemperature, videoMemory, power }

    /// Oldest first.
    private(set) var samples: [PanelSample] = []
    /// What this Mac has reported at least once.
    private(set) var reported: Set<Extra> = []

    mutating func append(_ sample: PanelSample) {
        // The clock never runs backwards, but two refreshes can fall on the same moment.
        if let last = samples.last, sample.time <= last.time { return }
        samples.append(sample)
        // One older sample stays, so that the curve reaches the left edge.
        while samples.count > 1, sample.time - samples[1].time >= Self.seconds { samples.removeFirst() }
        if samples.count > Self.capacity { samples.removeFirst(samples.count - Self.capacity) }

        if sample.cpuTemperature != nil { reported.insert(.cpuTemperature) }
        if sample.gpu != nil { reported.insert(.gpu) }
        if sample.gpuTemperature != nil { reported.insert(.gpuTemperature) }
        if sample.videoMemory != nil { reported.insert(.videoMemory) }
        if sample.power != nil { reported.insert(.power) }
    }

    /// The old rates include or lack the traffic of an adapter that was just switched.
    mutating func forgetNetwork() {
        for index in samples.indices { samples[index].network = nil }
    }

    mutating func forgetDisks() {
        for index in samples.indices { samples[index].disk = nil }
    }

    /// How many seconds before the newest sample each one was taken.
    var ages: [Double] {
        guard let last = samples.last else { return [] }
        return samples.map { last.time - $0.time }
    }

    /// Whether readings are missing between a sample and the one before, for example after sleep.
    func isAfterGap(_ index: Int) -> Bool {
        guard index > 0 else { return false }
        return samples[index].time - samples[index - 1].time > max(5, 3 * samples[index - 1].interval)
    }
}
