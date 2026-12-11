import Foundation

/// The fixed physical gear between cranks and trainer. With a single rear cog (Zwift Cog) the
/// flywheel speed the trainer reports is proportional to cadence, which is how a trainer without a
/// cadence sensor can still yield one.
public struct Gearing: Equatable, Sendable {
    public var chainringTeeth: Int
    public var cogTeeth: Int
    /// Wheel circumference the trainer assumes when turning flywheel speed into km/h.
    /// Measured on a Van Rysel D100: 60 rpm on 50/14 reads 27.0 km/h.
    public var wheelCircumference: Double

    public init(chainringTeeth: Int = 50, cogTeeth: Int = 14, wheelCircumference: Double = 2.1) {
        self.chainringTeeth = chainringTeeth
        self.cogTeeth = cogTeeth
        self.wheelCircumference = wheelCircumference
    }

    /// Crank rpm that produces the given trainer speed.
    public func cadence(atSpeed kmh: Double) -> Double {
        guard chainringTeeth > 0, wheelCircumference > 0 else { return 0 }
        let wheelRPM = kmh * 1000 / 60 / wheelCircumference
        return wheelRPM * Double(cogTeeth) / Double(chainringTeeth)
    }
}

/// Turns the trainer's speed stream into cadence, reading zero while the flywheel is coasting.
///
/// The trainer's power figure can't tell pedalling from coasting (it is derived from flywheel speed,
/// so it stays above zero while the flywheel spins down), but the speed can: a coasting flywheel
/// loses speed far faster than a rider who is still pedalling.
public struct CadenceEstimator: Sendable {
    public var gearing: Gearing
    public private(set) var cadence: Double = 0
    public private(set) var isCoasting = false

    private var samples: [(time: TimeInterval, speed: Double)] = []

    /// How far back to look when measuring the rate of change.
    static let window: TimeInterval = 1.0
    /// Losing speed faster than this (fraction per second) means nobody is pedalling.
    /// The D100 coasts down at roughly 15 % per second; steady riding stays within about 2 %.
    static let coastRate = -0.07
    /// Coasting ends once the speed stops falling this fast.
    static let resumeRate = -0.02
    /// Below this the flywheel is as good as stopped.
    static let minimumSpeed = 3.0

    public init(gearing: Gearing = Gearing()) {
        self.gearing = gearing
    }

    /// Feed one speed reading (km/h); returns the cadence in rpm.
    @discardableResult
    public mutating func update(speed: Double, at time: TimeInterval) -> Double {
        samples.append((time, speed))
        // Keep one sample at or beyond the window so there is always a full-length baseline.
        while samples.count > 2, time - samples[1].time >= Self.window { samples.removeFirst() }

        if let oldest = samples.first, time - oldest.time >= Self.window / 2, oldest.speed > 0 {
            let rate = (speed - oldest.speed) / oldest.speed / (time - oldest.time)
            if rate < Self.coastRate { isCoasting = true } else if rate > Self.resumeRate { isCoasting = false }
        }
        if speed < Self.minimumSpeed { isCoasting = false }

        cadence = isCoasting || speed < Self.minimumSpeed ? 0 : gearing.cadence(atSpeed: speed)
        return cadence
    }

    public mutating func reset() {
        samples.removeAll()
        cadence = 0
        isCoasting = false
    }
}

/// Produces the cumulative crank revolution count and last-revolution timestamp that Bluetooth
/// cadence fields use, from a cadence figure.
public struct CrankSynthesizer: Sendable {
    public private(set) var revolutions: UInt16 = 0
    /// Time of the most recent whole revolution, in 1/1024 s, wrapping at 65536.
    public private(set) var eventTime: UInt16 = 0

    private var fraction = 0.0
    private var lastTime: TimeInterval?

    public init() {}

    public mutating func update(cadence: Double, at time: TimeInterval) {
        defer { lastTime = time }
        guard let last = lastTime, time > last, cadence > 0 else { return }
        let perSecond = cadence / 60
        fraction += perSecond * (time - last)
        let whole = fraction.rounded(.down)
        guard whole >= 1 else { return }
        fraction -= whole
        revolutions &+= UInt16(truncatingIfNeeded: Int(whole))
        // The last whole revolution finished `fraction` of a turn ago.
        let completedAt = time - fraction / perSecond
        eventTime = UInt16(truncatingIfNeeded: Int((completedAt * 1024).rounded()))
    }
}

/// Rewrites the trainer's standard Bluetooth packets so they carry cadence.
public enum TrainerPackets {
    public static let fitnessMachineService = GATTUUID(short: 0x1826)
    public static let cyclingPowerService = GATTUUID(short: 0x1818)
    public static let indoorBikeData = GATTUUID(short: 0x2AD2)
    public static let fitnessMachineFeature = GATTUUID(short: 0x2ACC)
    public static let cyclingPowerMeasurement = GATTUUID(short: 0x2A63)

    public struct BikeData: Equatable, Sendable {
        public var speed: Double?
        public var cadence: Double?
        public var power: Int?
    }

    private static func u16(_ b: [UInt8], _ i: Int) -> Int { Int(b[i]) | Int(b[i + 1]) << 8 }

    /// Decodes the fields of an FTMS Indoor Bike Data packet that matter here.
    public static func parseIndoorBikeData(_ p: [UInt8]) -> BikeData? {
        guard p.count >= 2 else { return nil }
        let flags = u16(p, 0)
        var i = 2
        var out = BikeData()
        func take(_ size: Int) -> Int? {
            guard i + size <= p.count else { return nil }
            defer { i += size }
            return size == 2 ? u16(p, i) : 0
        }
        if flags & 0x0001 == 0 { guard let v = take(2) else { return nil }; out.speed = Double(v) / 100 }
        if flags & 0x0002 != 0 { guard take(2) != nil else { return nil } }
        if flags & 0x0004 != 0 { guard let v = take(2) else { return nil }; out.cadence = Double(v) / 2 }
        if flags & 0x0008 != 0 { guard take(2) != nil else { return nil } }
        if flags & 0x0010 != 0 { guard take(3) != nil else { return nil } }
        if flags & 0x0020 != 0 { guard take(2) != nil else { return nil } }
        if flags & 0x0040 != 0 {
            guard let v = take(2) else { return nil }
            out.power = Int(Int16(truncatingIfNeeded: v))
        }
        return out
    }

    /// Adds (or replaces) the instantaneous cadence field of an FTMS Indoor Bike Data packet,
    /// leaving every other byte as the trainer sent it.
    public static func settingCadence(_ rpm: Double, inIndoorBikeData p: [UInt8]) -> [UInt8] {
        guard p.count >= 2 else { return p }
        let flags = u16(p, 0)
        var offset = 2
        if flags & 0x0001 == 0 { offset += 2 }
        if flags & 0x0002 != 0 { offset += 2 }
        guard offset <= p.count else { return p }
        let value = UInt16(max(0, min(rpm * 2, 65535)).rounded())
        let field = [UInt8(value & 0xFF), UInt8(value >> 8)]
        var out = p
        if flags & 0x0004 != 0 {
            guard offset + 2 <= p.count else { return p }
            out.replaceSubrange(offset..<(offset + 2), with: field)
        } else {
            out[0] |= 0x04
            out.insert(contentsOf: field, at: offset)
        }
        return out
    }

    /// Marks cadence as supported in the FTMS Fitness Machine Feature value.
    public static func addingCadenceFeature(_ feature: [UInt8]) -> [UInt8] {
        guard !feature.isEmpty else { return feature }
        var out = feature
        out[0] |= 0x02
        return out
    }

    /// Adds (or replaces) crank revolution data in a Cycling Power Measurement packet.
    public static func settingCrankData(revolutions: UInt16, eventTime: UInt16,
                                        inPowerMeasurement p: [UInt8]) -> [UInt8] {
        guard p.count >= 4 else { return p }
        let flags = u16(p, 0)
        var offset = 4
        if flags & 0x0001 != 0 { offset += 1 } // pedal power balance
        if flags & 0x0004 != 0 { offset += 2 } // accumulated torque
        if flags & 0x0010 != 0 { offset += 6 } // wheel revolution data
        guard offset <= p.count else { return p }
        let field = [UInt8(revolutions & 0xFF), UInt8(revolutions >> 8), UInt8(eventTime & 0xFF), UInt8(eventTime >> 8)]
        var out = p
        if flags & 0x0020 != 0 {
            guard offset + 4 <= p.count else { return p }
            out.replaceSubrange(offset..<(offset + 4), with: field)
        } else {
            out[0] |= 0x20
            out.insert(contentsOf: field, at: offset)
        }
        return out
    }
}

/// The bridge's data path: every value the trainer sends passes through here on its way to the app.
public struct CadenceInjector: Sendable {
    public private(set) var estimator: CadenceEstimator
    private var crank = CrankSynthesizer()
    public private(set) var latest = TrainerPackets.BikeData()

    public var gearing: Gearing {
        get { estimator.gearing }
        set { estimator.gearing = newValue }
    }

    public init(gearing: Gearing = Gearing()) {
        estimator = CadenceEstimator(gearing: gearing)
    }

    /// Rewrites a notification from the trainer.
    public mutating func notification(_ uuid: GATTUUID, _ value: [UInt8], at time: TimeInterval) -> [UInt8] {
        switch uuid {
        case TrainerPackets.indoorBikeData:
            guard let data = TrainerPackets.parseIndoorBikeData(value), let speed = data.speed else { return value }
            let cadence = estimator.update(speed: speed, at: time)
            crank.update(cadence: cadence, at: time)
            latest = TrainerPackets.BikeData(speed: speed, cadence: cadence, power: data.power)
            return TrainerPackets.settingCadence(cadence, inIndoorBikeData: value)
        case TrainerPackets.cyclingPowerMeasurement:
            return TrainerPackets.settingCrankData(revolutions: crank.revolutions, eventTime: crank.eventTime,
                                                   inPowerMeasurement: value)
        default:
            return value
        }
    }

    /// Rewrites a value the app reads from the trainer.
    public func readValue(_ uuid: GATTUUID, _ value: [UInt8]) -> [UInt8] {
        uuid == TrainerPackets.fitnessMachineFeature ? TrainerPackets.addingCadenceFeature(value) : value
    }

    public mutating func reset() {
        estimator.reset()
        crank = CrankSynthesizer()
        latest = TrainerPackets.BikeData()
    }
}
