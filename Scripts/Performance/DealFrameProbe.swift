import AppKit
import SwiftUI
import QuartzCore
import KonkanCore

// This probe records delivery of main-runloop display-link callbacks while the REAL table
// renders. It does not claim that each callback represents a newly presented application frame.
private struct Sample: Codable {
    let callbackTime: Double
    let displayTimestamp: Double
    let targetTimestamp: Double
    let nominalInterval: Double
    let stage: String
}
private struct Marker: Codable { let name: String; let time: Double }
private struct StageSummary: Codable {
    let stage: String
    let callbackCount: Int
    let observedCallbackHz: Double?
    let medianCallbackGapMS: Double?
    let p95CallbackGapMS: Double?
    let maxCallbackGapMS: Double?
    let gapsOver25MS: Int
    let gapsOver50MS: Int
    let gapsOver100MS: Int
    let estimatedMissedCallbacks: Int
}
private struct Report: Codable {
    let measurement: String
    let limitations: [String]
    /// Absolute Core Animation clock origin for aligning relative callbacks with Instruments.
    let probeStartMediaTime: Double
    let playerCount: Int
    let windowWidth: Double
    let windowHeight: Double
    let backingScale: Double
    let stageSummaries: [StageSummary]
    let markers: [Marker]
    let samples: [Sample]
}

@MainActor private final class Probe: NSObject, NSApplicationDelegate {
    private let model = TableModel()
    private var window: NSWindow!
    private var displayLink: CADisplayLink?
    private var samples: [Sample] = []
    private var markers: [Marker] = []
    private var began: Double = 0
    private var phase = "warming"
    private let players = min(4, max(2, Int(ProcessInfo.processInfo.environment["KONKAN_BENCH_PLAYERS"] ?? "4") ?? 4))
    private let output = ProcessInfo.processInfo.environment["KONKAN_BENCH_OUTPUT"] ?? "/tmp/konkan-deal-callbacks.json"

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        AppSettings.shared.cardFaces = .classic
        AppSettings.shared.cardBacks = .classic
        let width = Double(ProcessInfo.processInfo.environment["KONKAN_BENCH_WIDTH"] ?? "1180") ?? 1180
        let height = Double(ProcessInfo.processInfo.environment["KONKAN_BENCH_HEIGHT"] ?? "850") ?? 850
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                          styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.title = "Konkan — Deal callback benchmark"
        window.contentView = NSHostingView(rootView: GameTableView(model: model).preferredColorScheme(.dark))
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        began = CACurrentMediaTime()
        displayLink = (window.screen ?? NSScreen.main)!.displayLink(target: self, selector: #selector(tick(_:)))
        displayLink?.add(to: .main, forMode: .common)
        markers.append(Marker(name: "window_visible", time: 0))
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            phase = "idle_baseline"
            mark("idle_baseline_begin")
            try? await Task.sleep(for: .seconds(2))
            phase = "deal"
            model.animatesDeal = true
            mark("newGame_begin")
            model.newGame(playerCount: min(4, max(2, players)), difficulty: .hard, turnDuration: 60)
            mark("newGame_returned")
            var prior: TableModel.DealStage?
            while model.isDealing {
                if prior != model.dealStage {
                    prior = model.dealStage
                    mark(stageName())
                }
                try? await Task.sleep(for: .milliseconds(25))
            }
            mark("deal_finished")
            phase = "postdeal_idle"
            try? await Task.sleep(for: .seconds(2))
            finish()
        }
    }
    private func mark(_ name: String) { markers.append(Marker(name: name, time: CACurrentMediaTime() - began)) }
    private func stageName() -> String {
        guard phase == "deal" else { return phase }
        switch model.dealStage {
        case .shuffling: return "shuffling"
        case .dealing: return "dealing"
        case .collecting: return "collecting"
        case nil: return "postdeal_idle"
        }
    }
    @objc private func tick(_ link: CADisplayLink) {
        samples.append(Sample(callbackTime: CACurrentMediaTime() - began,
                              displayTimestamp: link.timestamp, targetTimestamp: link.targetTimestamp,
                              nominalInterval: link.targetTimestamp - link.timestamp, stage: stageName()))
    }
    private func finish() {
        displayLink?.invalidate()
        let names = ["idle_baseline", "shuffling", "dealing", "collecting", "postdeal_idle"]
        let summaries = names.map { name -> StageSummary in
            let values = samples.filter { $0.stage == name }
            let gaps = zip(samples, samples.dropFirst()).compactMap { previous, current -> Double? in
                previous.stage == name && current.stage == name ? current.callbackTime - previous.callbackTime : nil
            }.sorted()
            let nominal = values.map(\.nominalInterval).filter { $0 > 0 }.sorted()
            let period = nominal.isEmpty ? 1.0 / 60 : nominal[nominal.count / 2]
            func percentile(_ fraction: Double) -> Double? {
                gaps.isEmpty ? nil : gaps[min(gaps.count - 1, Int(Double(gaps.count - 1) * fraction))] * 1000
            }
            let span = (values.last?.callbackTime ?? 0) - (values.first?.callbackTime ?? 0)
            return StageSummary(stage: name, callbackCount: values.count,
                observedCallbackHz: span > 0 ? Double(max(0, values.count - 1)) / span : nil,
                medianCallbackGapMS: percentile(0.5), p95CallbackGapMS: percentile(0.95), maxCallbackGapMS: gaps.last.map { $0 * 1000 },
                gapsOver25MS: gaps.filter { $0 > 0.025 }.count, gapsOver50MS: gaps.filter { $0 > 0.05 }.count,
                gapsOver100MS: gaps.filter { $0 > 0.1 }.count,
                estimatedMissedCallbacks: gaps.reduce(0) { $0 + max(0, Int(($1 / period).rounded()) - 1) })
        }
        let report = Report(measurement: "Main-runloop CADisplayLink callback delivery, not rendered/presented FPS",
            limitations: ["Dedicated harness hosts unchanged GameTableView and card assets, bypassing splash/menu and sound.",
                          "A callback is not proof of a newly rendered frame; use Animation Hitches/Core Animation trace for presentation metrics.",
                          "Window size, display refresh, thermal state and Debug/Release configuration affect results.",
                          "Gaps across stage boundaries are excluded from per-stage gap statistics."],
            probeStartMediaTime: began,
            playerCount: players, windowWidth: window.contentView!.bounds.width, windowHeight: window.contentView!.bounds.height,
            backingScale: window.backingScaleFactor, stageSummaries: summaries, markers: markers, samples: samples)
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            try encoder.encode(report).write(to: URL(fileURLWithPath: output), options: .atomic)
            print("Saved callback timing report: \(output)")
            for summary in summaries {
                print("\(summary.stage): \(summary.callbackCount) callbacks; p95gap \(summary.p95CallbackGapMS ?? 0)ms; maxgap \(summary.maxCallbackGapMS ?? 0)ms; >50ms \(summary.gapsOver50MS)")
            }
        } catch { fputs("Could not save timing report: \(error)\n", stderr) }
        NSApp.terminate(nil)
    }
}

@main private struct DealFrameProbe {
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = Probe()
        app.delegate = delegate
        app.run()
        _ = delegate
    }
}
