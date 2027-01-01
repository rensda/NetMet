import CSMC
import Foundation
import IOKit

public struct Fan: Equatable {
    /// Stays the same on one Mac, for example "F0".
    public var id: String
    /// Apple gives its fans no names, so this is a number in the language of NetMet.
    public var name: String
    /// Revolutions per minute. Nil if there is no reading right now.
    public var rpm: Double?

    public init(id: String, name: String, rpm: Double? = nil) {
        self.id = id
        self.name = name
        self.rpm = rpm
    }

    /// Below this, a fan stands still.
    public static let slowest = 1.0
}

extension Fan {
    /// The keys of all fans. They are numbered without gaps, so the first one that is missing ends the search.
    static func keys(isReadable: (String) -> Bool) -> [String] {
        Array((0..<10).map { "F\($0)Ac" }.prefix(while: isReadable))
    }

    /// The name of a fan that is not numbered. The German word alone is also the plural, which is what the table has.
    public static var single: String { Language.shown == .german ? "Lüfter" : "Fan" }

    static func list(keys: [String], read: (String) -> Double?) -> [Fan] {
        keys.enumerated().map { index, key in
            let rpm = read(key).flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
            return Fan(id: String(key.prefix(2)), name: keys.count == 1 ? single : tr("Lüfter {}", index + 1), rpm: rpm)
        }
    }
}

/// Reads how fast the fans turn. A MacBook Air has none.
public final class FanReader {
    private let smc = netmet_smc_open()
    /// Fans never come or go, so they are only looked for once.
    private(set) lazy var keys = Fan.keys { key in
        var value: Float = 0
        return netmet_smc_read_float(smc, key, &value)
    }

    public init() {}

    deinit {
        if smc != 0 { IOServiceClose(smc) }
    }

    /// Always the same fans in the same order.
    public func read() -> [Fan] {
        Fan.list(keys: keys) { key in
            var value: Float = 0
            return netmet_smc_read_known_float(smc, key, &value) ? Double(value) : nil
        }
    }
}
