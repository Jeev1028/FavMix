import XCTest
@testable import FavMix

private func t(_ n: Int, _ s: Source = .local) -> Track {
    Track(id: "\(s.rawValue):\(n)", title: "T\(n)", source: s, persistentID: s == .appleMusic ? UInt64(n) : nil,
          filename: s == .local ? "\(n).mp3" : nil)
}

final class PlayQueueTests: XCTestCase {
    func testOrderAndEnd() {
        var q = PlayQueue(seed: 1)
        q.load([t(0), t(1), t(2)], start: 1)
        XCTAssertEqual(q.current?.id, "local:1")
        XCTAssertEqual(q.advance(auto: true)?.id, "local:2")
        XCTAssertNil(q.advance(auto: true))
        XCTAssertEqual(q.previous()?.id, "local:1")
    }

    func testRepeat() {
        var q = PlayQueue(seed: 1)
        q.load([t(0), t(1)], start: 1)
        q.repeatMode = .all
        XCTAssertEqual(q.advance(auto: true)?.id, "local:0")
        q.repeatMode = .one
        XCTAssertEqual(q.advance(auto: true)?.id, "local:0")  // auto: same track
        XCTAssertEqual(q.advance(auto: false)?.id, "local:1") // manual: moves on
    }

    func testShuffleKeepsCurrentFirstAndAllTracksOnce() {
        var q = PlayQueue(seed: 42)
        let all = (0..<20).map { t($0) }
        q.setShuffle(true)
        q.load(all, start: 7)
        XCTAssertEqual(q.current?.id, "local:7")
        var seen = [q.current!.id]
        while let n = q.advance(auto: true) { seen.append(n.id) }
        XCTAssertEqual(Set(seen), Set(all.map(\.id)))
        XCTAssertEqual(seen.count, 20)
        XCTAssertNotEqual(seen, all.map(\.id)) // actually shuffled
    }

    func testUnshuffleRestoresOrderAtCurrent() {
        var q = PlayQueue(seed: 3)
        q.load((0..<5).map { t($0) }, start: 0)
        q.setShuffle(true)
        _ = q.advance(auto: true)
        let cur = q.current!
        q.setShuffle(false)
        XCTAssertEqual(q.current, cur)
        XCTAssertEqual(q.upcoming.map(\.title), (Int(cur.title.dropFirst())! + 1..<5).map { "T\($0)" })
    }
}

@MainActor
private final class MockEngine: PlaybackEngine {
    var onFinish: (@MainActor (Bool) -> Void)?
    var currentTime: TimeInterval = 0
    var played: [String] = []
    var stops = 0
    var failAll = false
    func play(_ track: Track) { played.append(track.id); if failAll { onFinish?(true) } }
    func pause() {}
    func resume() {}
    func stop() { stops += 1 }
    func seek(to time: TimeInterval) { currentTime = time }
}

@MainActor
final class CoordinatorTests: XCTestCase {
    func testEngineHandoffAtTrackEnd() {
        let am = MockEngine(), lo = MockEngine()
        let c = PlaybackCoordinator(engines: [.appleMusic: am, .local: lo])
        c.start([t(1, .appleMusic), t(2, .local), t(3, .appleMusic)], at: 0)
        XCTAssertEqual(am.played, ["appleMusic:1"])
        am.onFinish?(false)                      // Apple Music track ends -> local engine takes over
        XCTAssertEqual(lo.played, ["local:2"])
        XCTAssertEqual(am.stops, 1)
        lo.onFinish?(false)                      // local ends -> back to Apple Music
        XCTAssertEqual(am.played, ["appleMusic:1", "appleMusic:3"])
        XCTAssertEqual(lo.stops, 1)
        am.onFinish?(false)                      // end of queue
        XCTAssertFalse(c.isPlaying)
    }

    func testManualNextAcrossEngines() {
        let am = MockEngine(), lo = MockEngine()
        let c = PlaybackCoordinator(engines: [.appleMusic: am, .local: lo])
        c.start([t(1, .appleMusic), t(2, .local)], at: 0)
        c.next()
        XCTAssertEqual(c.current?.id, "local:2")
        XCTAssertEqual(lo.played, ["local:2"])
        c.previous()
        XCTAssertEqual(c.current?.id, "appleMusic:1")
    }

    func testFailingTracksAreSkippedWithoutLooping() {
        let am = MockEngine(), lo = MockEngine()
        am.failAll = true
        let c = PlaybackCoordinator(engines: [.appleMusic: am, .local: lo])
        c.cycleRepeat() // off -> all
        c.start([t(1, .appleMusic), t(2, .appleMusic)], at: 0)
        XCTAssertFalse(c.isPlaying)              // gave up instead of looping forever
        XCTAssertNotNil(c.lastError)
    }
}
