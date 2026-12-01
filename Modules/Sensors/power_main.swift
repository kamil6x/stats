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

        // menu-bar graph value (INFRA-191): average of the performance clusters, 4 GHz = 100%.
        // A parked P-cluster reports 0 and pulls the average down - the ROD-4 signal.
        // E clusters are the fallback only when no P cluster reported at all this tick.
        let pFreqs = snapshot.clusters.filter { $0.type == .performance }.compactMap { $0.frequency }
        let allFreqs = pFreqs.isEmpty ? snapshot.clusters.compactMap { $0.frequency } : pFreqs
        let fraction: Double? = allFreqs.isEmpty ? nil : min(allFreqs.reduce(0, +) / Double(allFreqs.count) / 4000, 1)

        let package = snapshot.packagePower ?? 0
        self.menuBar.widgets.filter { $0.isActive }.forEach { (w: SWidget) in
            switch w.item {
            case let widget as LineChart:
                if let fraction { widget.setValue(fraction) }
            case let widget as BarChart:
                if let fraction { widget.setValue([[ColorValue(fraction)]]) }
            case let widget as Mini:
                if let fraction { widget.setValue(fraction) }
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

