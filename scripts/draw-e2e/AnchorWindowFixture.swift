//
//  AnchorWindowFixture.swift
//  A window owned by another process, for the anchoring test: Luno never
//  anchors drawings to its own windows. SIGUSR1 moves it, SIGUSR2 changes
//  its title (another page), SIGINT closes the window (the app stays active). Built and run by scripts/test-draw-anywhere.sh.
//
//    anchor-window x y width height    (AppKit frame)
//

import AppKit

let arguments = CommandLine.arguments.dropFirst().compactMap { Double($0) }
let frame = arguments.count == 4 ? CGRect(x: arguments[0], y: arguments[1], width: arguments[2], height: arguments[3]) : CGRect(x: 200, y: 200, width: 640, height: 420)
let app = NSApplication.shared
app.setActivationPolicy(.regular)
let window = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
window.title = "Luno anchor fixture"
let label = NSTextField(labelWithString: "A diagram to draw on")
label.font = .boldSystemFont(ofSize: 30)
label.frame = CGRect(x: 40, y: frame.height / 2 - 20, width: frame.width - 80, height: 44)
window.contentView?.addSubview(label)
window.makeKeyAndOrderFront(nil)
// macOS 15+ no longer lets a background tool take the front with activate(ignoringOtherApps:),
// so another app's window (System Settings, an editor) could cover the fixture.
window.orderFrontRegardless()
app.activate()
signal(SIGUSR1, SIG_IGN)
signal(SIGUSR2, SIG_IGN)
let move = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
move.setEventHandler {
    MainActor.assumeIsolated {
        var moved = window.frame
        moved.origin.x += 120
        moved.origin.y -= 80
        window.setFrame(moved, display: true)
    }
}
move.resume()
let retitle = DispatchSource.makeSignalSource(signal: SIGUSR2, queue: .main)
retitle.setEventHandler { MainActor.assumeIsolated { window.title = "Another page" } }
retitle.resume()
signal(SIGINT, SIG_IGN)
let close = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
close.setEventHandler { MainActor.assumeIsolated { window.orderOut(nil) } }
close.resume()
print("ready")
fflush(stdout)
app.run()
