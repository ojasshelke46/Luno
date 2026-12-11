//
//  VoiceAndDrawingTests.swift
//  LunoTests
//
//  Which Sarvam voice speaks each reply, and how voices are named in the panel.
//

import Testing
@testable import Luno

@MainActor
struct VoiceAndDrawingTests {
    @Test func hindiAndEnglishUseTheV4FlashVoiceOthersUseV3() {
        let settings = SarvamVoiceSettings(model: .bulbulV4Flash, bulbulV2Speaker: "anushka", bulbulV3Speaker: "ishita",
                                           bulbulV4FlashSpeaker: "simran_enhi_companion")
        #expect(settings.voice(forTTSLanguageCode: "hi-IN") == (.bulbulV4Flash, "simran_enhi_companion"))
        #expect(settings.voice(forTTSLanguageCode: "en-IN") == (.bulbulV4Flash, "simran_enhi_companion"))
        // Other languages use v3 with the same person, so it's still one speaker.
        #expect(settings.voice(forTTSLanguageCode: "ta-IN") == (.bulbulV3, "simran"))
        let noTwin = SarvamVoiceSettings(model: .bulbulV4Flash, bulbulV2Speaker: "anushka", bulbulV3Speaker: "ishita",
                                         bulbulV4FlashSpeaker: "shalini_enhi_companion")
        #expect(noTwin.voice(forTTSLanguageCode: "kn-IN") == (.bulbulV3, "ishita"))
        #expect(settings.availableVoiceNames.first == SarvamVoiceCatalog.defaultBulbulV4FlashSpeaker)
    }

    @Test func voicesHaveReadableNames() {
        #expect(SarvamVoiceCatalog.displayName(forSpeaker: "ishita_enhi_companion") == "Ishita · companion")
        #expect(SarvamVoiceCatalog.displayName(forSpeaker: "priya") == "Priya")
        #expect(SarvamVoiceCatalog.bulbulV4FlashSpeakers.allSatisfy { $0.contains("_enhi_") })
    }
}
