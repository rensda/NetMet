import NetMetCore
import XCTest
@testable import NetMet

final class ReadingsTests: XCTestCase {
    private func size(_ bytes: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .memory)
    }

    func testDetailsShowEverythingMeasured() {
        let gigabyte: UInt64 = 1 << 30
        var disk = RateHistory()
        disk.append(Rate(download: 12_300_000, upload: 4_500_000))
        let readings = Readings(diskHistory: disk, cpu: 0.12, memory: MemoryUsage(used: 20 * gigabyte, total: 36 * gigabyte),
                                gpu: GPUReading(load: 0.34, memory: MemoryUsage(used: 3 * gigabyte, total: 36 * gigabyte)),
                                temperatures: Temperatures(cpu: 52.2, gpu: 48), power: PowerReading(system: 8.4))
        let read = RateFormatter.string(12_300_000, peak: 0, unit: .bytes), written = RateFormatter.string(4_500_000, peak: 0, unit: .bytes)
        XCTAssertEqual(readings.details(temperatureUnit: .celsius), [
            "CPU: 12 %, 52 °C",
            "RAM: \(size(20 * gigabyte)) von \(size(36 * gigabyte))",
            "GPU: 34 %, 48 °C",
            "VRAM: \(size(3 * gigabyte)) von \(size(36 * gigabyte)) gemeinsamem Speicher",
            "Festplatte: liest \(read), schreibt \(written)",
            "Verbrauch: \(WattFormatter.string(8.4))",
        ])
        XCTAssertEqual(readings.details(temperatureUnit: .fahrenheit).first, "CPU: 12 %, 126 °F")
    }

    func testDetailsLeaveOutWhatIsMissing() {
        XCTAssertEqual(Readings().details(temperatureUnit: .celsius), ["Strom: auf diesem Mac nicht messbar"])
        let readings = Readings(cpu: 0.12, gpu: GPUReading(load: 0.34), temperatures: Temperatures(gpu: 48))
        XCTAssertEqual(readings.details(temperatureUnit: .celsius), ["CPU: 12 %", "GPU: 34 %, 48 °C", "Strom: auf diesem Mac nicht messbar"])
        XCTAssertEqual(Readings(temperatures: Temperatures(cpu: 52)).details(temperatureUnit: .celsius).first, "CPU: 52 °C")
    }
}
