import NetMetCore
import XCTest
@testable import NetMet

/// The current values in the panel.
final class ReadingsTests: XCTestCase {
    private let gigabyte: UInt64 = 1 << 30

    private func state(_ readings: Readings, disk: Rate? = nil, unit: TemperatureUnit = .celsius) -> PanelState {
        var state = PanelState(locale: Locale(identifier: "de_DE"), readings: readings)
        state.settings.temperatureUnit = unit
        state.settings.videoMemoryUnit = .gigabytes
        state.history.append(PanelSample(time: 1, disk: disk, cpu: readings.cpu, gpu: readings.gpu?.load, videoMemory: readings.gpu?.memory?.share,
                                         cpuTemperature: readings.temperatures.cpu, gpuTemperature: readings.temperatures.gpu, power: readings.power?.system))
        return state
    }

    private func texts(_ state: PanelState) -> [String] {
        PanelDevice.allCases.filter { $0 != .network && $0 != .cooling }.map { device in
            let lines = state.lines(of: device).map { [$0.name, $0.value?.text, $0.addition].compactMap { $0 }.joined(separator: " ") }
            return "\(device.title): " + lines.joined(separator: ", ")
        }
    }

    func testShowsEverythingMeasured() {
        let readings = Readings(cpu: 0.12, memory: MemoryUsage(used: 20 * gigabyte, total: 36 * gigabyte),
                                gpu: GPUReading(load: 0.34, memory: MemoryUsage(used: 3 * gigabyte, total: 36 * gigabyte)),
                                temperatures: Temperatures(cpu: 52.2, gpu: 48), power: PowerReading(system: 8.4))
        XCTAssertEqual(texts(state(readings, disk: Rate(download: 12_300_000, upload: 4_500_000))), [
            "Festplatte: Liest 12,3 MB/s, Schreibt 4,5 MB/s",
            "CPU: Auslastung 12 %, Temperatur 52 °C",
            "GPU: Auslastung 34 %, Temperatur 48 °C, VRAM 3,0 GB von 36 GB",
            "RAM: Auslastung 56 %, Belegt 20,0 GB von 36 GB, Frei 16,0 GB",
            "Strom: Verbrauch 8,4 W",
        ])
        XCTAssertEqual(texts(state(readings, unit: .fahrenheit))[1], "CPU: Auslastung 12 %, Temperatur 126 °F")
    }

    func testLeavesOutWhatIsNeverReported() {
        let nothing = state(Readings())
        XCTAssertEqual(texts(nothing)[1...2], ["CPU: Auslastung kein Messwert", "GPU: Auslastung kein Messwert"])
        XCTAssertFalse(nothing.devices.contains(.power))
        let some = state(Readings(cpu: 0.12, gpu: GPUReading(load: 0.34), temperatures: Temperatures(gpu: 48)))
        XCTAssertEqual(texts(some)[1...2], ["CPU: Auslastung 12 %", "GPU: Auslastung 34 %, Temperatur 48 °C"])
    }

    /// A value that is only missing right now keeps its place.
    func testKeepsTheLineOfAMissingValue() {
        var state = state(Readings(cpu: 0.12, temperatures: Temperatures(cpu: 52)))
        state.readings.temperatures.cpu = nil
        XCTAssertEqual(texts(state)[1], "CPU: Auslastung 12 %, Temperatur kein Messwert")
        XCTAssertEqual(state.summary(of: .cpu).map(\.number), ["12", "–"])
    }

    func testTheBatterySaysWhereThePowerGoes() {
        func lines(_ power: PowerReading) -> [PanelState.Line] { Array(state(Readings(power: power)).lines(of: .power).dropFirst()) }
        func line(_ name: String, _ number: String?, _ addition: String? = nil) -> PanelState.Line {
            PanelState.Line(name: name, value: number.map { PanelValue(number: $0, unit: "W") }, addition: addition)
        }
        XCTAssertEqual(lines(PowerReading(system: 8.4, input: 45.2, battery: 36.8, adapterRating: 96, isConnected: true)), [line("Netzteil", "45,2", "von 96 W"), line("Akku lädt mit", "36,8")])
        XCTAssertEqual(lines(PowerReading(system: 40, input: 30, battery: -10, isConnected: true)), [line("Netzteil", "30,0"), line("Akku gibt ab", "10,0")])
        XCTAssertEqual(lines(PowerReading(system: 8, input: 8, battery: 0, isConnected: true)), [line("Netzteil", "8,0"), line("Akku lädt nicht", nil)])
        // Then it is the same as the consumption.
        XCTAssertEqual(lines(PowerReading(system: 8, battery: -8)), [])
    }

    func testTheBatterySaysHowWornItIsAndHowLongItLasts() {
        func lines(_ condition: BatteryReading?) -> [String] {
            state(Readings(power: PowerReading(system: 8, condition: condition))).batteryLines.map { "\($0.name) \($0.value?.text ?? "")" }
        }
        let wear = BatteryWear(capacity: 0.92, cycles: 212)
        XCTAssertEqual(lines(nil), [])
        XCTAssertEqual(lines(BatteryReading(wear: wear, time: .left(222))), ["Restlaufzeit 3:42 Std.", "Zustand 92 %", "Ladezyklen 212"])
        XCTAssertEqual(lines(BatteryReading(wear: wear, time: .untilFull(65))), ["Voll in 1:05 Std.", "Zustand 92 %", "Ladezyklen 212"])
        // Plugged in without charging.
        XCTAssertEqual(lines(BatteryReading(wear: wear)), ["Zustand 92 %", "Ladezyklen 212"])
        XCTAssertEqual(lines(BatteryReading(time: .left(nil))), ["Restlaufzeit kein Messwert", "Zustand kein Messwert", "Ladezyklen kein Messwert"])
    }

    func testWarmAndHotTemperaturesStandOut() {
        let state = state(Readings())
        XCTAssertEqual([79.4, 79.6, 89.4, 89.6].map { state.temperature($0).heat }, [.calm, .warm, .warm, .hot])
    }
}
