import Foundation

/// Timing constants of the FluxEngine flux representation: a 12 MHz tick, and
/// one byte per event with a 6-bit interval plus pulse and index flags.
public enum Flux {
    public static let tickFrequency = 12_000_000.0
    public static let nsPerTick = 1_000_000_000.0 / tickFrequency
    public static let pulse: UInt8 = 0x80
    public static let index: UInt8 = 0x40
    public static let desync: UInt8 = 0x00
    /// Synthetic event, only produced by `FluxmapReader`.
    public static let eof = 0x100
}

/// A stream of flux transitions for (usually) one track.
public struct Fluxmap: Sendable, Equatable {
    public private(set) var bytes: [UInt8] = []
    public private(set) var ticks: Int = 0

    public init() {}

    public init(bytes: [UInt8]) {
        appendBytes(bytes)
    }

    public var isEmpty: Bool { bytes.isEmpty }
    public var durationNs: Double { Double(ticks) * Flux.nsPerTick }

    public mutating func appendBytes(_ data: [UInt8]) {
        for b in data { ticks += Int(b & 0x3f) }
        bytes.append(contentsOf: data)
    }

    public mutating func appendInterval(_ interval: Int) {
        var remaining = max(interval, 0)
        while remaining >= 0x3f {
            bytes.append(0x3f)
            remaining -= 0x3f
        }
        bytes.append(UInt8(remaining))
        ticks += max(interval, 0)
    }

    public mutating func appendPulse() {
        if bytes.isEmpty { bytes.append(0) }
        bytes[bytes.count - 1] |= Flux.pulse
    }

    public mutating func appendIndex() {
        if bytes.isEmpty { bytes.append(0) }
        bytes[bytes.count - 1] |= Flux.index
    }

    /// Appends a bitstream where every set bit is a flux transition and each
    /// bit cell is `clockNs` long.
    public mutating func appendBits(_ bits: [Bool], clockNs: Double) {
        var nowTicks = Double(ticks)
        let clockTicks = clockNs / Flux.nsPerTick
        for bit in bits {
            nowTicks += clockTicks
            if bit {
                appendInterval(Int(nowTicks) - ticks)
                appendPulse()
            }
        }
        let delta = Int(nowTicks) - ticks
        if delta != 0 { appendInterval(delta) }
    }

    /// Splits at desync markers (only found in version 1 FL2 files).
    public func split() -> [Fluxmap] {
        bytes.split(separator: Flux.desync).map { Fluxmap(bytes: Array($0)) }
    }

    /// Timestamps of the index marks, in nanoseconds from the start.
    public func indexMarksNs() -> [Double] {
        var marks: [Double] = []
        var total = 0
        var previous = -1
        for b in bytes {
            total += Int(b & 0x3f)
            if b & Flux.index != 0 {
                if total != previous { marks.append(Double(total) * Flux.nsPerTick) }
                previous = total
            }
        }
        return marks
    }

    /// Intervals between successive pulses, in ticks.
    public func pulseIntervals() -> [Int] {
        var out: [Int] = []
        var pending = 0
        for b in bytes {
            pending += Int(b & 0x3f)
            if b & Flux.pulse != 0 {
                out.append(pending)
                pending = 0
            }
        }
        return out
    }

    /// True if the capture holds at least one whole revolution from index
    /// mark to index mark, which is what a flux archive (SCP) stores. Quick
    /// reads by the clock don't.
    public var isIndexAligned: Bool { indexMarksNs().count >= 2 }

    /// Length of one revolution: the distance between two index marks; else
    /// `recorded`, what the flux file says; else measured from the flux
    /// itself, if the capture is long enough to contain its own beginning a
    /// second time. Nil if none of that is to be had.
    public func revolutionNs(recorded: Double? = nil) -> Double? {
        let marks = indexMarksNs()
        if marks.count >= 2 { return marks[1] - marks[0] }
        if let recorded, recorded > 0 { return recorded }
        return repeatDistanceNs()
    }

    /// Looks for the place where the flux starts over, by searching for a
    /// second occurrence of a long run of pulse intervals from near the
    /// start. Disk rotation makes the two copies differ by a tick or so per
    /// interval, so the comparison is tolerant.
    func repeatDistanceNs() -> Double? {
        let intervals = pulseIntervals()
        let patternStart = 64
        let patternLength = 1500
        let allowedMisses = patternLength / 25
        guard intervals.count > patternStart + 2 * patternLength else { return nil }

        // No drive turns faster than about 400 rpm.
        let minimum = Int(140e6 / Flux.nsPerTick)
        var distance = 0
        var candidate = patternStart
        while candidate < intervals.count - patternLength, distance < minimum {
            distance += intervals[candidate]
            candidate += 1
        }

        while candidate + patternLength <= intervals.count {
            var misses = 0
            for i in 0..<patternLength {
                let a = intervals[patternStart + i]
                if abs(intervals[candidate + i] - a) > max(3, a / 5) {
                    misses += 1
                    if misses > allowedMisses { break }
                }
            }
            if misses <= allowedMisses { return Double(distance) * Flux.nsPerTick }
            distance += intervals[candidate]
            candidate += 1
        }
        return nil
    }

    /// Exactly one revolution of the track, starting at the index mark if
    /// there is one.
    ///
    /// With two index marks that is the flux between them. Captures with
    /// fewer marks (FluxEngine's files often hold 1.2 revolutions and a single
    /// mark) need `periodNs`, the known length of a revolution; without it
    /// the whole fluxmap is returned.
    public func firstRevolution(periodNs: Double? = nil) -> Fluxmap {
        var first: Int?
        for (i, b) in bytes.enumerated() where b & Flux.index != 0 {
            if let start = first {
                if i > start + 1 {
                    var slice = Array(bytes[(start + 1)...i])
                    slice[slice.count - 1] &= ~Flux.index
                    return Fluxmap(bytes: slice)
                }
            } else {
                first = i
            }
        }

        guard let periodNs, periodNs > 0 else { return self }
        let period = Int((periodNs / Flux.nsPerTick).rounded())
        // Tick position at the end of each byte.
        var ends: [Int] = []
        ends.reserveCapacity(bytes.count)
        var total = 0
        for b in bytes {
            total += Int(b & 0x3f)
            ends.append(total)
        }
        guard total > period else { return self }

        /// Index of the first byte ending after `tick`.
        func byteIndex(after tick: Int) -> Int {
            var low = 0
            var high = ends.count
            while low < high {
                let middle = (low + high) / 2
                if ends[middle] <= tick { low = middle + 1 } else { high = middle }
            }
            return low
        }

        // Take one period's worth of flux, as close to the index mark as the
        // capture allows, then rotate it so that it starts at the mark.
        let mark = first.map { ends[$0] } ?? 0
        let windowStart = min(mark, total - period)
        let from = byteIndex(after: windowStart)
        let to = byteIndex(after: windowStart + period)
        let pivot = min(max(first.map { $0 + 1 } ?? from, from), to)
        var slice = Array(bytes[pivot..<to]) + Array(bytes[from..<pivot])
        for i in slice.indices { slice[i] &= ~Flux.index }
        return Fluxmap(bytes: slice)
    }
}

/// A position within a fluxmap.
public struct FluxPosition: Sendable, Equatable {
    public var bytes = 0
    public var ticks = 0
    public var zeroes = 0
    public var ns: Double { Double(ticks) * Flux.nsPerTick }
}

/// Tunables for flux decoding. The defaults match FluxEngine's.
public struct DecoderSettings: Sendable, Hashable, Codable {
    /// Ignore pulses with intervals shorter than this, in fractions of a clock.
    public var pulseDebounceThreshold = 0.30
    /// Amount of error to tolerate in pulse timing, in fractions of a clock.
    public var bitErrorThreshold = 0.40
    /// Refuse to detect clocks shorter than this, to avoid false positives.
    public var minimumClockUs = 0.75
    public var pllAdjust = 0.04
    public var pllPhase = 0.60
    public var fluxScale = 1.0
    /// How many times to retry each track in the event of a read failure.
    public var retries = 5

    public init() {}
}

/// A cursor over a fluxmap's raw bytes.
public struct FluxmapReader {
    public let bytes: [UInt8]
    public let totalTicks: Int
    public let settings: DecoderSettings
    public private(set) var position = FluxPosition()

    public init(_ fluxmap: Fluxmap, settings: DecoderSettings = DecoderSettings()) {
        bytes = fluxmap.bytes
        totalTicks = fluxmap.ticks
        self.settings = settings
    }

    public var eof: Bool { position.bytes >= bytes.count }
    public var durationNs: Double { Double(totalTicks) * Flux.nsPerTick }

    public mutating func rewind() { position = FluxPosition() }
    public mutating func seek(_ pos: FluxPosition) { position = pos }
    public mutating func setZeroes(_ zeroes: Int) { position.zeroes = zeroes }

    /// Reads up to the next event; returns the event flags and the ticks
    /// consumed.
    public mutating func nextEvent() -> (event: Int, ticks: Int) {
        var ticks = 0
        while position.bytes < bytes.count {
            let b = bytes[position.bytes]
            position.bytes += 1
            ticks += Int(b & 0x3f)
            if b == 0 || b & (Flux.pulse | Flux.index) != 0 {
                position.ticks += ticks
                return (Int(b & 0xc0), ticks)
            }
        }
        position.ticks += ticks
        return (Flux.eof, ticks)
    }

    @discardableResult
    public mutating func findEvent(_ event: UInt8) -> (found: Bool, ticks: Int) {
        var ticks = 0
        while !eof {
            let e = nextEvent()
            ticks += e.ticks
            if e.event == Flux.eof { return (false, ticks) }
            if e.event & Int(event) != 0 { return (true, ticks) }
        }
        return (false, ticks)
    }

    /// Reads one pulse-to-pulse interval, merging pulses closer together than
    /// the debounce threshold.
    public mutating func readInterval(clockTicks: Int) -> Int {
        let threshold = Int(Double(clockTicks) * settings.pulseDebounceThreshold)
        var ticks = 0
        while ticks <= threshold {
            let r = findEvent(Flux.pulse)
            if !r.found { break }
            ticks += r.ticks
        }
        return ticks
    }

    public mutating func seekToIndexMark() {
        findEvent(Flux.index)
        position.zeroes = 0
    }

    /// Advances to the next occurrence of the pattern and returns the detected
    /// clock in nanoseconds, or 0 at the end of the fluxmap.
    public mutating func seekToPattern(_ pattern: FluxMatcher) -> Double {
        let n = pattern.intervals
        var candidates = [Int](repeating: 0, count: n + 1)
        var positions = [FluxPosition](repeating: position, count: n + 1)
        let threshold = settings.bitErrorThreshold

        while !eof {
            if let match = pattern.matches(candidates: candidates, threshold: threshold) {
                seek(positions[n - match.intervals])
                position.zeroes = match.zeroes
                let clockNs = match.clock * Flux.nsPerTick
                if clockNs > settings.minimumClockUs * 1000 { return clockNs }
            }
            for i in 0..<n {
                positions[i] = positions[i + 1]
                candidates[i] = candidates[i + 1]
            }
            candidates[n] = findEvent(Flux.pulse).ticks
            positions[n] = position
        }
        return 0
    }
}

public struct FluxMatch {
    public var clock: Double
    public var intervals: Int
    public var zeroes: Int
}

public protocol FluxMatcher: Sendable {
    /// Number of pulse intervals this matcher needs to look at.
    var intervals: Int { get }
    /// Tests the newest intervals in `candidates` (the last element being the
    /// most recent).
    func matches(candidates: [Int], threshold: Double) -> FluxMatch?
}

/// A raw bit pattern to look for in the flux stream, independent of clock.
public struct FluxPattern: FluxMatcher {
    public let bitCount: Int
    public let highZeroes: Int
    public let gaps: [Int]
    let length: Int
    let lowZero: Bool

    public init(bits: Int, pattern: UInt64) {
        precondition(pattern != 0 && bits >= 1 && bits <= 64)
        bitCount = bits
        let lowBit = pattern.trailingZeroBitCount
        let top: UInt64 = 1 << 63
        var p = pattern << UInt64(64 - bits)
        var zeroes = 0
        while p & top == 0 {
            p <<= 1
            zeroes += 1
        }
        highZeroes = zeroes

        var gaps: [Int] = []
        var length = 0
        while p != top {
            var interval = 0
            repeat {
                p <<= 1
                interval += 1
            } while p & top == 0
            gaps.append(interval)
            length += interval
        }
        self.length = length
        lowZero = lowBit != 0
        if lowZero { gaps.append(lowBit + 1) }
        self.gaps = gaps
    }

    public var intervals: Int { gaps.count }

    public func matches(candidates: [Int], threshold: Double) -> FluxMatch? {
        let start = candidates.count - gaps.count
        let exact = gaps.count - (lowZero ? 1 : 0)
        var candidateLength = 0
        for i in 0..<exact { candidateLength += candidates[start + i] }
        if candidateLength == 0 { return nil }

        let clock = Double(candidateLength) / Double(length)
        for i in 0..<exact {
            let expected = clock * Double(gaps[i])
            let error = abs((expected - Double(candidates[start + i])) / clock)
            if error > threshold { return nil }
        }
        if lowZero {
            // The trailing gap only has to be at least as long as expected.
            let expected = clock * Double(gaps[exact])
            let error = (expected - Double(candidates[start + exact])) / clock
            if error > threshold { return nil }
        }
        return FluxMatch(clock: clock, intervals: gaps.count, zeroes: highZeroes)
    }
}

/// Tries several matchers in turn.
public struct FluxMatchers: FluxMatcher {
    let matchers: [any FluxMatcher]
    public let intervals: Int

    public init(_ matchers: [any FluxMatcher]) {
        self.matchers = matchers
        intervals = matchers.map(\.intervals).max() ?? 0
    }

    public func matches(candidates: [Int], threshold: Double) -> FluxMatch? {
        for m in matchers {
            if let match = m.matches(candidates: candidates, threshold: threshold) { return match }
        }
        return nil
    }
}

/// Histogram-based clock estimate for a track, used by the flux inspector.
public struct ClockEstimate: Sendable {
    public var buckets = [Int](repeating: 0, count: 256)
    public var medianTicks = 0
    public var peakStartTicks = 0
    public var peakEndTicks = 0

    public var medianUs: Double { Double(medianTicks) * Flux.nsPerTick / 1000 }

    public init(_ fluxmap: Fluxmap, noiseFloorFactor: Double = 0.01, signalLevelFactor: Double = 0.05) {
        for interval in fluxmap.pulseIntervals() where interval <= 0xff {
            buckets[interval] += 1
        }
        let maxCount = buckets.max() ?? 0
        let minCount = buckets.min() ?? 0
        let noiseFloor = Int(Double(minCount) + Double(maxCount - minCount) * noiseFloorFactor)
        let signalLevel = Int(Double(minCount) + Double(maxCount - minCount) * signalLevelFactor)

        guard let pulseIndex = buckets.firstIndex(where: { $0 > signalLevel }) else { return }
        var lo = pulseIndex
        while lo > 0, buckets[lo] >= noiseFloor { lo -= 1 }
        var hi = pulseIndex
        while hi < 255, buckets[hi] >= noiseFloor { hi += 1 }

        let total = buckets[lo..<hi].reduce(0, +)
        var count = 0
        var median = lo
        while median < hi {
            count += buckets[median]
            if count > total / 2 { break }
            median += 1
        }
        peakStartTicks = lo
        peakEndTicks = hi
        medianTicks = median
    }
}
