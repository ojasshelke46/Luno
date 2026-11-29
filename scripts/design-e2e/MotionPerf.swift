//
//  MotionPerf.swift
//  The CPU budget: Luno's idle loops must stay under 2% of one core. Shows
//  the cursor-sized mascot on screen in each state for a few seconds and
//  measures this process's CPU time (user + system) over that window.
//

import AppKit
import SwiftUI

@main
struct MotionPerf {
    static func cpuSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        func seconds(_ time: timeval) -> Double { Double(time.tv_sec) + Double(time.tv_usec) / 1_000_000 }
        return seconds(usage.ru_utime) + seconds(usage.ru_stime)
    }

    static func main() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        LunoDS.FontFace.registerBundledFonts(in: URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("Luno/Fonts"))
        let window = NSWindow(contentRect: CGRect(x: 40, y: 40, width: 120, height: 120), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.level = .floating
        window.orderFrontRegardless()
        Task { @MainActor in
            var failures = 0
            let budgets: [(MascotState, Double, Double?)] = [(.idle, 2.0, 0.5), (.idle, 2.0, nil), (.sleeping, 2.0, nil), (.listening, 6.0, nil)]
            for (state, budget, frozen) in budgets {
                window.contentView = NSHostingView(rootView: LunoMascotView(state: state, size: 28, audioLevel: 0.4, frozenTime: frozen).padding(40))
                try? await Task.sleep(for: .seconds(1))
                let start = cpuSeconds(), wall = ContinuousClock.now
                try? await Task.sleep(for: .seconds(5))
                let elapsed = Double((ContinuousClock.now - wall).components.seconds) + Double((ContinuousClock.now - wall).components.attoseconds) / 1e18
                let percent = (cpuSeconds() - start) / elapsed * 100
                let ok = percent < budget
                if !ok { failures += 1 }
                print(String(format: "%@  %@%@ mascot at 28 pt: %.2f%% CPU (budget %.0f%%)", ok ? "PASS" : "FAIL", frozen == nil ? "" : "still ", state.title.lowercased(), percent, budget))
            }
            window.contentView = NSView()
            try? await Task.sleep(for: .seconds(1))
            let start = cpuSeconds()
            try? await Task.sleep(for: .seconds(3))
            let hidden = (cpuSeconds() - start) / 3 * 100
            print(String(format: "%@  nothing animating: %.2f%% CPU", hidden < 0.5 ? "PASS" : "FAIL", hidden))
            if hidden >= 0.5 { failures += 1 }
            exit(failures == 0 ? 0 : 1)
        }
        NSApp.run()
    }
}
