//
//  Power.swift
//  Tests
//
//  Throttle warning detection for the Power module (fork addition, ROD-4).
//

import XCTest

import Sensors

class PowerThrottleTests: XCTestCase {
    private let parked: [Double?] = [0, 0, 0, 0]
    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    // one reading per second from t0 for `seconds` seconds; returns how many readings fired
    private func run(_ detector: inout ThrottleDetector, from start: TimeInterval, seconds: Int, elevated: Bool = true, mhz: [Double?]? = nil) -> Int {
        var fired = 0
        for i in 0..<seconds where detector.update(elevated: elevated, pClusterMHz: mhz ?? self.parked, now: self.t0 + start + Double(i)) {
            fired += 1
        }
        return fired
    }

    func testFiresOnceAfterTenMinutes() {
        var detector = ThrottleDetector()
        XCTAssertEqual(self.run(&detector, from: 0, seconds: 600), 0)
        XCTAssertTrue(detector.update(elevated: true, pClusterMHz: self.parked, now: self.t0 + 600))
        XCTAssertEqual(self.run(&detector, from: 601, seconds: 3600), 0)
    }

    func testClearResetsAndAllowsRepost() {
        var detector = ThrottleDetector()
        XCTAssertEqual(self.run(&detector, from: 0, seconds: 700), 1)
        XCTAssertFalse(detector.update(elevated: false, pClusterMHz: self.parked, now: self.t0 + 700))
        XCTAssertNil(detector.since)
        XCTAssertEqual(self.run(&detector, from: 701, seconds: 600), 0)
        XCTAssertEqual(self.run(&detector, from: 1301, seconds: 1), 1)
    }

    func testOneActiveClusterOrNominalPressureBreaksTheStreak() {
        var detector = ThrottleDetector()
        XCTAssertEqual(self.run(&detector, from: 0, seconds: 500), 0)
        XCTAssertEqual(self.run(&detector, from: 500, seconds: 1, mhz: [0, 0, 0, 1260]), 0)
        XCTAssertEqual(self.run(&detector, from: 501, seconds: 599), 0)
        XCTAssertEqual(self.run(&detector, from: 1100, seconds: 1, elevated: false), 0)
        XCTAssertEqual(self.run(&detector, from: 1101, seconds: 600), 0)
        XCTAssertEqual(self.run(&detector, from: 1701, seconds: 1), 1)
    }

    func testMissingReadingsNeitherResetNorFire() {
        var detector = ThrottleDetector()
        XCTAssertEqual(self.run(&detector, from: 0, seconds: 300), 0)
        XCTAssertEqual(self.run(&detector, from: 300, seconds: 5, mhz: []), 0)
        XCTAssertEqual(self.run(&detector, from: 305, seconds: 5, mhz: [0, nil, 0, 0]), 0)
        XCTAssertEqual(detector.since, self.t0)
        XCTAssertEqual(self.run(&detector, from: 310, seconds: 291), 1)
    }

    func testLongGapRestartsTheStreak() {
        var detector = ThrottleDetector()
        XCTAssertEqual(self.run(&detector, from: 0, seconds: 500), 0)
        // e.g. the Mac slept for an hour: the condition was not observed, so it is not "continuous"
        XCTAssertEqual(self.run(&detector, from: 4100, seconds: 600), 0)
        XCTAssertEqual(detector.since, self.t0 + 4100)
        XCTAssertEqual(self.run(&detector, from: 4700, seconds: 1), 1)
    }
}
