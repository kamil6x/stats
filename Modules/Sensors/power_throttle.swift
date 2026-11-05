//
//  power_throttle.swift
//  Sensors
//
//  Throttle warning for the Power module (fork addition, ROD-4). The M3 Ultra in ms-2026 has a fault where
//  thermal pressure sits at Heavy/Trapping/Sleeping while every P-cluster is parked at 0 MHz, and the Mac
//  runs 6-10x slower until a restart. When that holds for 10 minutes, post ONE local notification, and post
//  again only after the condition has cleared and come back. Local only: the phone/watch push for the same
//  event is a separate cron watcher (mbp-2025 ~/bin/ms2026-pressure-watch.sh).
//

import Foundation
import notify
import UserNotifications

public struct ThrottleDetector {
    public static let holdFor: TimeInterval = 600
    // a gap in readings longer than this (sleep, reader stall) restarts the streak: "continuously" must mean it
    public static let maxGap: TimeInterval = 60

    public private(set) var since: Date? = nil
    private var lastSeen: Date? = nil
    private var notified: Bool = false

    public init() {}

    // elevated: thermal pressure Heavy or worse; pClusterMHz: one entry per P-cluster (nil = no reading).
    // Returns true exactly once per episode, on the first reading after the condition has held for holdFor.
    // A tick without P-cluster readings (reader warm-up, a skipped IOReport delta) changes nothing.
    public mutating func update(elevated: Bool, pClusterMHz: [Double?], now: Date = Date()) -> Bool {
        guard !pClusterMHz.isEmpty, !pClusterMHz.contains(where: { $0 == nil }) else { return false }
        defer { self.lastSeen = now }

        guard elevated, pClusterMHz.allSatisfy({ $0 == 0 }) else {
            self.since = nil
            self.notified = false
            return false
        }

        if let lastSeen = self.lastSeen, now.timeIntervalSince(lastSeen) > Self.maxGap {
            self.since = nil
        }
        let since = self.since ?? now
        self.since = since

        guard !self.notified, now.timeIntervalSince(since) >= Self.holdFor else { return false }
        self.notified = true
        return true
    }

    // the pressure level powermetrics prints as "Current pressure level", from the public notify(3) key in
    // <libkern/OSThermalNotification.h>: 0 Nominal, 1 Moderate, 2 Heavy, 3 Trapping, 4 Sleeping
    private static let pressureToken: Int32? = {
        var token: Int32 = 0
        return notify_register_check("com.apple.system.thermalpressurelevel", &token) == NOTIFY_STATUS_OK ? token : nil
    }()

    public static func pressureElevated() -> Bool {
        var level: UInt64 = 0
        if let token = self.pressureToken, notify_get_state(token, &level) == NOTIFY_STATUS_OK {
            return level >= 2
        }
        // fallback: ProcessInfo folds the 5 levels into 4 and its Moderate/Heavy mapping is undocumented,
        // so anything above nominal counts
        return ProcessInfo.processInfo.thermalState != .nominal
    }

    public static func notify() {
        let content = UNMutableNotificationContent()
        content.title = "Mac Studio throttled"
        content.body = "P-cores off for 10 min (hardware fault). Restart the Mac to clear it."

        let request = UNNotificationRequest(identifier: "Stats_Power_throttled", content: content, trigger: nil)
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert]) { granted, _ in
            guard granted else { return }
            center.add(request) { (error: Error?) in
                if let err = error {
                    print(err)
                }
            }
        }
    }
}
