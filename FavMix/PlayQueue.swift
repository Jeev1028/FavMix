import Foundation

/// Small deterministic RNG (splitmix64) so shuffle is testable.
struct SeededRNG: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64 = .random(in: 1...UInt64.max)) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

/// Pure queue logic: ordering, shuffle, repeat. No playback here.
struct PlayQueue {
    private(set) var tracks: [Track] = []
    private(set) var order: [Int] = []   // indices into tracks, in play order
    private(set) var pos = 0
    private(set) var shuffle = false
    var repeatMode: RepeatMode = .off
    private var rng: SeededRNG

    init(seed: UInt64 = .random(in: 1...UInt64.max)) { rng = SeededRNG(seed: seed) }

    var count: Int { tracks.count }
    var current: Track? { order.indices.contains(pos) ? tracks[order[pos]] : nil }
    var upcoming: [Track] { order.dropFirst(pos + 1).map { tracks[$0] } }

    mutating func load(_ newTracks: [Track], start: Int) {
        tracks = newTracks
        let s = newTracks.indices.contains(start) ? start : 0
        if shuffle { reshuffle(keeping: newTracks.isEmpty ? nil : s) }
        else { order = Array(newTracks.indices); pos = s }
    }

    mutating func setShuffle(_ on: Bool) {
        let cur = order.indices.contains(pos) ? order[pos] : nil
        shuffle = on
        guard !tracks.isEmpty else { return }
        if on { reshuffle(keeping: cur) } else { order = Array(tracks.indices); pos = cur ?? 0 }
    }

    /// Next track, or nil at the end. `auto` = the track ended by itself (repeat-one applies).
    mutating func advance(auto: Bool) -> Track? {
        guard !tracks.isEmpty else { return nil }
        if auto && repeatMode == .one { return current }
        if pos + 1 < order.count { pos += 1; return current }
        guard repeatMode != .off else { return nil }
        if shuffle { reshuffle(keeping: nil) } else { pos = 0 }
        return current
    }

    mutating func previous() -> Track? {
        guard !tracks.isEmpty else { return nil }
        if pos > 0 { pos -= 1 } else if repeatMode != .off { pos = order.count - 1 }
        return current
    }

    private mutating func reshuffle(keeping first: Int?) {
        var rest = Array(tracks.indices)
        if let first { rest.removeAll { $0 == first } }
        rest.shuffle(using: &rng)
        order = (first.map { [$0] } ?? []) + rest
        pos = 0
    }
}
