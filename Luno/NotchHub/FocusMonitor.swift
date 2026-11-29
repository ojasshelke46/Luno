//
//  FocusMonitor.swift
//  Luno
//
//  Whether a macOS Focus (Do Not Disturb, Work, …) is on, so the notch keeps
//  quiet: notices become a small dot. Uses INFocusStatusCenter, which asks
//  the user once; if they decline, Luno behaves as if no Focus is on.
//

import Combine
import Foundation
import Intents

@MainActor
final class FocusMonitor: ObservableObject {
    @Published private(set) var isFocused = false
    private var timer: Timer?

    func start() {
        // Only the real app has the usage description macOS requires; asking
        // from a test binary would get the process terminated.
        guard Bundle.main.bundleIdentifier == "in.luno.app" else { return }
        let center = INFocusStatusCenter.default
        if center.authorizationStatus == .notDetermined {
            center.requestAuthorization { @Sendable _ in
                Task { @MainActor [weak self] in self?.refresh() }
            }
        }
        refresh()
        // macOS posts no notification for Focus changes; a light check is enough.
        timer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    func refresh() {
        let center = INFocusStatusCenter.default
        guard center.authorizationStatus == .authorized else { isFocused = false; return }
        isFocused = center.focusStatus.isFocused ?? false
    }
}
