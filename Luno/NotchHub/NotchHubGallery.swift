//
//  NotchHubGallery.swift
//  Luno
//
//  Every Notch Hub state for the Luno Gallery, with sample content, drawn
//  at half size so they fit side by side.
//

import SwiftUI

@MainActor
enum NotchHubGallery {
    static func register() {
        LunoGalleryContent.extraSections = [
            ("Notch: collapsed, peek and notice", { AnyView(smallStates) }),
            ("Notch: Home with ideas", { AnyView(scaled(model { $0.mode = .expanded; $0.ideas = sampleIdeas; $0.jobs = Array(sampleJobs.prefix(2)) })) }),
            ("Notch: Chat (empty)", { AnyView(scaled(model { $0.mode = .expanded; $0.tab = .chat })) }),
        ]
    }

    /// Laid out at full size, then scaled. `scaleEffect` doesn't shrink
    /// layout, so the outer frame states the scaled size explicitly.
    private static var smallStates: some View {
        VStack(alignment: .leading, spacing: LunoDS.Spacing.lg) {
            HStack(alignment: .top, spacing: LunoDS.Spacing.lg) {
                frame(model { $0.voiceStatus = .listening; $0.jobs = [sampleJobs[1]] }, CGSize(width: 300, height: 60), "Listening, one helper")
                frame(model { $0.jobs = [sampleJobs[0]] }, CGSize(width: 300, height: 60), "A job needs you")
            }
            HStack(alignment: .top, spacing: LunoDS.Spacing.lg) {
                frame(model { $0.mode = .peek; $0.voiceStatus = .listening; $0.audioLevel = 0.5; $0.liveTranscript = "Settings mein jaake dark mode on karo" },
                      CGSize(width: 500, height: 150), "Hotkey held")
                frame(model { $0.mode = .notice; $0.notice = .init(jobID: "c", title: "Three laptops under 80k", helper: .research, succeeded: true) },
                      CGSize(width: 500, height: 150), "Helper finished")
            }
        }
        .fixedSize()
        .scaleEffect(0.6, anchor: .topLeading)
        .frame(width: 620, height: 180, alignment: .topLeading)
    }

    private static func frame(_ model: NotchHubModel, _ size: CGSize, _ caption: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            NotchHubRootView(model: model).frame(width: size.width, height: size.height).background(LunoDS.Colors.cream)
            Text(caption).lunoText(.caption)
        }
    }

    private static func scaled(_ model: NotchHubModel) -> some View {
        NotchHubRootView(model: model).frame(width: 800, height: 600)
            .scaleEffect(0.6, anchor: .topLeading)
            .frame(width: 480, height: 360, alignment: .topLeading)
    }

    private static func model(_ configure: (NotchHubModel) -> Void) -> NotchHubModel {
        let model = NotchHubModel()
        model.notchSize = CGSize(width: 185, height: 32)
        model.mascotFrozenTime = 0.5
        configure(model)
        return model
    }

    static let sampleJobs: [NotchHubModel.JobSummary] = [
        .init(id: "a", title: "Delete files older than a year", activity: "Waiting for you", isRunning: true, stepsDone: 1, stepsTotal: 4,
              question: .init(title: "Delete 14 files from Downloads?", detail: "They're all older than a year.", isApproval: true, options: []),
              summary: "", failure: nil, finishedAt: nil),
        .init(id: "b", title: "Compare 3 laptops under 80k", activity: "Searching the web", isRunning: true, stepsDone: 2, stepsTotal: 5,
              question: nil, summary: "", failure: nil, finishedAt: nil),
    ]

    static let sampleIdeas = [
        Idea(app: "gmail", kind: "gmail-reply", text: "Draft a reply to Priya about moving standup to 10:30", task: "Draft a reply"),
        Idea(app: "googlecalendar", kind: "calendar-prep", text: "Prepare notes for your 4 pm OJT review", task: "Prepare notes"),
    ]
}
