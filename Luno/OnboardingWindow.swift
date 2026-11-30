//
//  OnboardingWindow.swift
//  Luno
//
//  First run: a large panel with the 160 pt mascot. Welcome, then one card
//  per permission with a live status chip and a button that opens System
//  Settings (Luno acts each one out: listening for the mic, pointing for
//  Accessibility, covering its eyes for Screen Recording), then "Start".
//

import AVFoundation
import AppKit
import SwiftUI

@MainActor
final class OnboardingWindowController {
    private var panel: LunoPanel?
    private let companionManager: CompanionManager

    init(companionManager: CompanionManager) {
        self.companionManager = companionManager
    }

    func show() {
        if panel == nil {
            let panel = LunoPanel(size: CGSize(width: 760, height: 540), activates: true) {
                OnboardingView(companionManager: self.companionManager) { [weak self] in self?.close() }
            }
            panel.level = .floating
            self.panel = panel
        }
        panel?.center()
        NSApp.activate(ignoringOtherApps: true)
        panel?.makeKeyAndOrderFront(nil)
    }

    func close() {
        panel?.closeAnimated()
        panel = nil
    }
}

struct OnboardingView: View {
    @ObservedObject var companionManager: CompanionManager
    let close: () -> Void
    @Environment(\.lunoPalette) private var palette
    @State private var page = 0
    @State private var hovered: String?

    var body: some View {
        HStack(spacing: LunoDS.Spacing.xl) {
            VStack {
                Spacer()
                LunoMascotView(state: mascotState, size: 160, audioLevel: companionManager.currentAudioPowerLevel)
                    .animation(LunoDS.Motion.stateChange, value: mascotState)
                Spacer()
                HStack(spacing: 6) {
                    ForEach(0..<3, id: \.self) { index in
                        Capsule(style: .circular).fill(index == page ? LunoDS.Colors.lunoYellow : palette.mutedFill)
                            .overlay(Capsule(style: .circular).strokeBorder(palette.line, lineWidth: 2))
                            .frame(width: index == page ? 26 : 12, height: 12)
                    }
                }
                .animation(LunoDS.Motion.stateChange, value: page)
            }
            .frame(width: 220)
            Group {
                switch page {
                case 0: welcome
                case 1: permissions
                default: ready
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .id(page)
            .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .opacity))
        }
        .padding(LunoDS.Spacing.xl)
        .animation(LunoDS.Motion.popIn, value: page)
    }

    private var mascotState: MascotState {
        switch page {
        case 0: return .idle
        case 2: return .stepDone
        default:
            switch hovered ?? firstMissingPermission {
            case "mic": return .listening
            case "accessibility": return .drawing
            case "screen": return .shy
            case "content": return .thinking
            default: return .stepDone
            }
        }
    }

    private var firstMissingPermission: String? {
        if !companionManager.hasMicrophonePermission { return "mic" }
        if !companionManager.hasAccessibilityPermission { return "accessibility" }
        if !companionManager.hasScreenRecordingPermission { return "screen" }
        if !companionManager.hasScreenContentPermission { return "content" }
        return nil
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: LunoDS.Spacing.md) {
            Spacer()
            Text("Hi, I'm Luno.").font(LunoDS.headingFont(size: 48)).tracking(-1.4).foregroundStyle(palette.text)
            Text("I sit next to your cursor. Hold a key, ask out loud in English, Hindi or both, and I'll answer, point at things, draw on your screen, and hand bigger jobs to my helpers.")
                .lunoText(.body).foregroundStyle(palette.text).frame(maxWidth: 420, alignment: .leading)
            HStack(spacing: LunoDS.Spacing.xs) {
                ForEach(SubagentKind.allCases.prefix(5)) { kind in SubagentMascotView(kind: kind, phase: .working, size: 40) }
            }
            .padding(.vertical, LunoDS.Spacing.sm)
            LunoButton(title: "Let's set up", systemImage: "arrow.right", kind: .primary) { page = 1 }
            Spacer()
        }
    }

    private var permissions: some View {
        VStack(alignment: .leading, spacing: LunoDS.Spacing.sm) {
            Text("A few permissions").lunoText(.title).font(LunoDS.headingFont(size: 30)).foregroundStyle(palette.text)
            Text("Each one opens the right page of System Settings. Nothing leaves your Mac without you asking.")
                .lunoText(.callout).foregroundStyle(palette.secondaryText)
            ScrollView {
                VStack(spacing: LunoDS.Spacing.sm) {
                    permission("mic", "mic", "Microphone", "So I can hear you while you hold the talk key.", companionManager.hasMicrophonePermission) {
                        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
                            AVCaptureDevice.requestAccess(for: .audio) { @Sendable _ in }
                        } else if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    permission("accessibility", "hand.raised", "Accessibility", "So I hear the hotkey, find the exact button to point at, and can click and type when you ask.",
                               companionManager.hasAccessibilityPermission) { WindowPositionManager.explainAndRequestAccessibilityPermission() }
                    permission("screen", "rectangle.dashed.badge.record", "Screen Recording", "So I can see what you're asking about. I only look when you hold the key, and passwords are blurred first.",
                               companionManager.hasScreenRecordingPermission) { WindowPositionManager.requestScreenRecordingPermission() }
                    if companionManager.hasScreenRecordingPermission {
                        permission("content", "eye", "Screen Content", "So I can read what's in a window to answer about it.",
                                   companionManager.hasScreenContentPermission) { companionManager.requestScreenContentPermission() }
                    }
                    Text("Optional, for when you ask me to do things").lunoText(.caption).foregroundStyle(palette.secondaryText).padding(.top, LunoDS.Spacing.xxs)
                    permission("input", "keyboard", "Input Monitoring",
                               "So you can stop me any time: pressing Escape, typing or moving your mouse while I'm working stops me at once.",
                               companionManager.hasInputMonitoringPermission) { ComputerPermissions.requestInputMonitoring() }
                    permission("automation", "gearshape.2", "Automation",
                               "So I can switch dark mode and control Music or Spotify when you ask. macOS asks once for each app.",
                               companionManager.hasAutomationPermission) { ComputerPermissions.requestAutomation() }
                }
                .padding(.trailing, LunoDS.Shadow.small.width + 2)
                .padding(.bottom, LunoDS.Shadow.small.height + 2)
            }
            .scrollIndicators(.never)
            HStack {
                LunoButton(title: "Back", systemImage: "chevron.left", size: .small) { page = 0 }
                Spacer()
                LunoButton(title: companionManager.allPermissionsGranted ? "Next" : "Skip for now", systemImage: "arrow.right",
                           kind: companionManager.allPermissionsGranted ? .primary : .secondary) { page = 2 }
            }
        }
    }

    private func permission(_ id: String, _ icon: String, _ title: String, _ detail: String, _ granted: Bool, grant: @escaping () -> Void) -> some View {
        PermissionCard(icon: icon, title: title, detail: detail, isGranted: granted, grant: grant)
            .onHover { inside in hovered = inside ? id : (hovered == id ? nil : hovered) }
    }

    private var ready: some View {
        VStack(alignment: .leading, spacing: LunoDS.Spacing.md) {
            Spacer()
            Text("You're set.").font(LunoDS.headingFont(size: 48)).tracking(-1.4).foregroundStyle(palette.text)
            Text("Hold Control + Option and say hi. Let go when you're done talking.")
                .lunoText(.body).foregroundStyle(palette.text)
            HStack(spacing: LunoDS.Spacing.xs) {
                LunoChip(title: "⌃⌥ talk", systemImage: "mic.fill", fill: LunoDS.Colors.lunoYellow)
                LunoChip(title: "⌃⇧Space dictate")
                LunoChip(title: "⌃⇧D draw")
                LunoChip(title: "Hover the notch for your hub")
            }
            LunoButton(title: "Start", systemImage: "sparkle", kind: .primary) {
                companionManager.triggerOnboarding()
                close()
            }
            .padding(.top, LunoDS.Spacing.sm)
            Spacer()
        }
    }
}
