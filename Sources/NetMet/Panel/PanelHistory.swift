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
    /// Of every single core. Empty if there was no value.
    var cores: [Float] = []
    var memory: Double?
    var gpu: Double?
    var videoMemory: Double?
    /// In °C.
    var cpuTemperature: Double?
    var gpuTemperature: Double?
    /// In watts.
    var power: Double?
    /// Revolutions per minute, in the order of `Readings.fans`.
    var fans: [Double?] = []
    /// One for every connected adapter.
    var links: [LinkSample] = []
    /// In °C, in the order of `Readings.drives`.
    var drives: [Double?] = []
}

extension PanelSample {
    /// `samples` must not be empty. Missing values do not count. `interval` is the time from one mean to the next.
    init(meanOf samples: [PanelSample], interval: Double) {
        func mean(_ value: (PanelSample) -> Double?) -> Double? {
            let values = samples.compactMap(value)
            return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
        }
        func meanRate(_ rate: (PanelSample) -> Rate?) -> Rate? {
            guard let download = mean({ rate($0)?.download }), let upload = mean({ rate($0)?.upload }) else { return nil }
            return Rate(download: download, upload: upload)
        }
        let cores = (0..<(samples.map(\.cores.count).max() ?? 0)).map { core in
            let loads = samples.compactMap { sample -> Float? in core < sample.cores.count ? sample.cores[core] : nil }
            return loads.reduce(0, +) / Float(loads.count)
        }
        let fans = (0..<(samples.map(\.fans.count).max() ?? 0)).map { fan in
            mean { fan < $0.fans.count ? $0.fans[fan] : nil }
        }
        let drives = (0..<(samples.map(\.drives.count).max() ?? 0)).map { drive in
            mean { drive < $0.drives.count ? $0.drives[drive] : nil }
        }
        self.init(time: samples.reduce(0) { $0 + $1.time } / Double(samples.count), interval: max(interval, samples.map(\.interval).max() ?? 0),
                  network: meanRate { $0.network }, disk: meanRate { $0.disk }, cpu: mean { $0.cpu }, cores: cores, memory: mean { $0.memory }, gpu: mean { $0.gpu },
                  videoMemory: mean { $0.videoMemory }, cpuTemperature: mean { $0.cpuTemperature }, gpuTemperature: mean { $0.gpuTemperature }, power: mean { $0.power }, fans: fans, links: LinkSample.combined(samples), drives: drives)
    }
}

/// The lowest and the highest single reading of every value. Nil where there was none.
struct PanelExtremes: Equatable {
    typealias Extremes = ClosedRange<Double>

    var upload, download, traffic: Extremes?
    var read, written: Extremes?
    var cpu, memory, gpu, videoMemory: Extremes?
    var cpuTemperature, gpuTemperature: Extremes?
    var power: Extremes?
    var fans: [Extremes?]
    /// What happened in the whole time, by the ID of the adapter.
    var links: [String: LinkChange]

    init(of samples: some Collection<PanelSample>) {
        func extremes(_ value: (PanelSample) -> Double?) -> Extremes? {
            var extremes: Extremes?
            for sample in samples {
                guard let value = value(sample), value.isFinite else { continue }
                extremes = min(extremes?.lowerBound ?? value, value)...max(extremes?.upperBound ?? value, value)
            }
            return extremes
        }
        upload = extremes { $0.network?.upload }
        download = extremes { $0.network?.download }
        // Not the sum of both, because they can have their extremes at different times.
        traffic = extremes { $0.network?.total }
        read = extremes { $0.disk?.download }
        written = extremes { $0.disk?.upload }
        cpu = extremes { $0.cpu }
        memory = extremes { $0.memory }
        gpu = extremes { $0.gpu }
        videoMemory = extremes { $0.videoMemory }
        cpuTemperature = extremes { $0.cpuTemperature }
        gpuTemperature = extremes { $0.gpuTemperature }
        power = extremes { $0.power }
        fans = (0..<(samples.map(\.fans.count).max() ?? 0)).map { fan in
            extremes { fan < $0.fans.count ? $0.fans[fan] : nil }
        }
        links = [:]
        for sample in samples {
            for link in sample.links { links[link.id, default: LinkChange()].add(link.change) }
        }
    }
}

/// The last minutes. Apart from the histories of the menu bar, because those hold a fixed number of values.
struct PanelHistory: Equatable {
    /// How far it goes back.
    var range = TimeRange.one
    /// Two more points of the curve, so that the ones at the left edge are complete.
    private var seconds: Double { range.seconds + 2 * range.bucket }
    /// Enough for the fastest refresh rate.
    var capacity: Int { 2 * Int(seconds) + 5 }

    /// Values that not every Mac reports.
    enum Extra { case cpuTemperature, gpu, gpuTemperature, videoMemory, power, driveTemperature }

    /// Oldest first.
    private(set) var samples: [PanelSample] = []
    /// What this Mac has reported at least once.
    private(set) var reported: Set<Extra> = []
    /// Only if `samples` are means, which are lower than the highest reading. See `extremes`.
    private(set) var measured: PanelExtremes?

    mutating func append(_ sample: PanelSample) {
        // The clock never runs backwards, but two refreshes can fall on the same moment.
        if let last = samples.last, sample.time <= last.time { return }
        samples.append(sample)
        // One older sample stays, so that the curve reaches the left edge.
        // All others go at once, because after a long sleep there are thousands.
        let firstKept = samples.firstIndex { sample.time - $0.time < seconds } ?? 0
        if firstKept > 1 { samples.removeFirst(firstKept - 1) }
        if samples.count > capacity { samples.removeFirst(samples.count - capacity) }

        if sample.cpuTemperature != nil { reported.insert(.cpuTemperature) }
        if sample.gpu != nil { reported.insert(.gpu) }
        if sample.gpuTemperature != nil { reported.insert(.gpuTemperature) }
        if sample.videoMemory != nil { reported.insert(.videoMemory) }
        if sample.power != nil { reported.insert(.power) }
        if sample.drives.contains(where: { $0 != nil }) { reported.insert(.driveTemperature) }
    }

    /// The old rates include or lack the traffic of an adapter that was just switched.
    mutating func forgetNetwork() {
        for index in samples.indices { samples[index].network = nil }
    }

    mutating func forgetDisks() {
        for index in samples.indices { samples[index].disk = nil }
    }

    /// What the charts show for a range that is not longer than this one. In longer ranges a point is the mean of several samples,
    /// because an hour has far more of them than the chart has pixels.
    func shown(in range: TimeRange) -> PanelHistory {
        var shown = self
        shown.range = range
        guard let newest = samples.last else { return shown }
        let start = newest.time - range.seconds
        // One older sample stays here as well.
        let older = max(0, (samples.firstIndex { $0.time > start } ?? 0) - 1)
        guard range.bucket > 0 else {
            shown.samples = Array(samples[older...])
            return shown
        }
        shown.measured = PanelExtremes(of: samples[older...].filter { $0.time >= start })
        // The limits do not move with the time. Otherwise the whole curve would change with every sample.
        func bucket(_ time: Double) -> Double { (time / range.bucket).rounded(.down) }
        let first = min(bucket(samples[older].time), bucket(start) - 1)
        shown.samples = []
        var group: [PanelSample] = []
        for sample in samples.dropLast() where bucket(sample.time) >= first {
            if let last = group.last, bucket(last.time) != bucket(sample.time) {
                shown.samples.append(PanelSample(meanOf: group, interval: range.bucket))
                group = []
            }
            group.append(sample)
        }
        if !group.isEmpty { shown.samples.append(PanelSample(meanOf: group, interval: range.bucket)) }
        // The curve ends at the current value.
        shown.samples.append(newest)
        return shown
    }

    /// Of the single readings in the range. The older samples that only complete the curve do not count.
    var extremes: PanelExtremes {
        if let measured { return measured }
        let start = (samples.last?.time ?? 0) - range.seconds
        return PanelExtremes(of: samples.filter { $0.time >= start })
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
