//
//  power_main.swift
//  Sensors
//
//  The Power module (fork addition, INFRA-45): an Intel-Power-Gadget-style live view of
//  package/CPU/GPU/ANE power, per-cluster frequency, temperature and utilization.
//  Lives in the Sensors framework to share its IOReport/HID bridging; ships its own
//  power-config.plist. Apple Silicon only, and never spawns powermetrics.
//

import Cocoa
import Kit

public class Power: Module {
    private let popupView: PowerPopup = PowerPopup()
    private var reader: PowerReader? = nil
    private var throttle = ThrottleDetector()

    private var textValue: String {
        Store.shared.string(key: "\(self.name)_textWidgetValue", defaultValue: "$power W")
    }

    public init() {
        super.init(
            moduleType: .power,
            popup: self.popupView,
            configName: "power-config"
        )
        guard self.available else { return }

        self.reader = PowerReader(.power) { [weak self] value in
            if let value {
                self?.snapshotCallback(value)
            }
        }

        self.setReaders([self.reader])
    }

    public override func isAvailable() -> Bool {
        SystemKit.shared.device.arch == "arm64"
    }

    private func snapshotCallback(_ snapshot: PowerSnapshot) {
        guard self.enabled else { return }

        self.popupView.callback(snapshot)

        let pClusters = snapshot.clusters.filter { $0.type == .performance }.map { $0.frequency }
        if self.throttle.update(elevated: ThrottleDetector.pressureElevated(), pClusterMHz: pClusters) {
            ThrottleDetector.notify()
        }

        let package = snapshot.packagePower ?? 0
        self.menuBar.widgets.filter { $0.isActive }.forEach { (w: SWidget) in
            switch w.item {
            case let widget as TextWidget:
                var text = "\(self.textValue)"
                let pairs = TextWidget.parseText(text)
                pairs.forEach { pair in
                    var replacement: String? = nil
                    switch pair.key {
                    case "$power": replacement = String(format: "%.1f", package)
                    case "$cpu": replacement = String(format: "%.1f", snapshot.cpuPower ?? 0)
                    case "$gpu": replacement = String(format: "%.1f", snapshot.gpuPower ?? 0)
                    case "$ane": replacement = String(format: "%.1f", snapshot.anePower ?? 0)
                    default: return
                    }
                    if let replacement {
                        let key = pair.value.isEmpty ? pair.key : "\(pair.key).\(pair.value)"
                        text = text.replacingOccurrences(of: key, with: replacement)
                    }
                }
                widget.setValue(text)
            default: break
            }
        }
    }
}

// MARK: - CPU Frequency module (INFRA-191)

// A menu-bar graph of the average performance-core frequency, scaled so 4 GHz = 100%.
// Kamil 2026-11-30: "add a graph to the Power display top bar in macos with processor frequency
// 4 ghz being 100%", then "the tab is not Power it's actually CPU Frequency" and "it should take
// the average of the performance cores and use that as a % bar". Why (ROD-4): the Mac Studio's
// fault parks or slows the P-clusters; this shows it at a glance without opening a popup.
public class CPUFrequency: Module {
    private var reader: ClusterFrequencyReader? = nil

    // 4 GHz = 100%, per Kamil's spec (the M3 Ultra P-core top is 4.056 GHz)
    private static let fullScaleMHz: Double = 4000

    public init() {
        super.init(
            moduleType: .cpuFrequency,
            configName: "cpufreq-config"
        )
        guard self.available else { return }

        self.reader = ClusterFrequencyReader(.cpuFrequency) { [weak self] value in
            if let value {
                self?.snapshotCallback(value)
            }
        }

        self.setReaders([self.reader])
    }

    public override func isAvailable() -> Bool {
        SystemKit.shared.device.arch == "arm64"
    }

    private func snapshotCallback(_ snapshot: PowerSnapshot) {
        guard self.enabled else { return }

        // average of the performance clusters; a parked cluster reports 0 and pulls the
        // average down, which is exactly the signal (ROD-4). E clusters are the fallback
        // only when no P cluster reported at all this tick.
        let pFreqs = snapshot.clusters.filter { $0.type == .performance }.compactMap { $0.frequency }
        let freqs = pFreqs.isEmpty ? snapshot.clusters.compactMap { $0.frequency } : pFreqs
        guard !freqs.isEmpty else { return }
        let fraction = min(freqs.reduce(0, +) / Double(freqs.count) / CPUFrequency.fullScaleMHz, 1)

        self.menuBar.widgets.filter { $0.isActive }.forEach { (w: SWidget) in
            switch w.item {
            case let widget as LineChart: widget.setValue(fraction)
            case let widget as BarChart: widget.setValue([[ColorValue(fraction)]])
            case let widget as Mini: widget.setValue(fraction)
            default: break
            }
        }
    }
}
