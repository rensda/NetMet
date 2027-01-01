/// All values in watts. Nil means that this Mac does not report the value.
public struct PowerReading: Equatable {
    /// What the whole Mac is using right now.
    public var system: Double?
    /// What arrives through the charging cable.
    public var input: Double?
    /// What flows into the battery. Negative while the battery is being drained.
    public var battery: Double?
    /// What the power adapter can deliver at most.
    public var adapterRating: Int?
    public var isConnected: Bool
    /// Nil on a Mac without a battery.
    public var condition: BatteryReading?

    public init(system: Double? = nil, input: Double? = nil, battery: Double? = nil, adapterRating: Int? = nil, isConnected: Bool = false,
                condition: BatteryReading? = nil) {
        self.system = system
        self.input = input
        self.battery = battery
        self.adapterRating = adapterRating
        self.isConnected = isConnected
        self.condition = condition
    }
}
