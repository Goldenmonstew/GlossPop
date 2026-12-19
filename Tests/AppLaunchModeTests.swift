import AVFAudio
import XCTest
@testable import GlossPop

final class AppLaunchModeTests: XCTestCase {
    private let englishVoice = SpeechVoice(
        identifier: "com.apple.voice.test.en-GB", language: "en-GB", name: "Test voice",
        quality: .standard, isSystemDefault: true, isNovelty: false, isPersonal: false
    )

    func testRuntimeGuardKeepsXCTestHostIdle() {
        XCTAssertEqual(
            AppRuntimeGuard.lifecycleDisposition(isXCTestLoaded: true, isTestHostBuild: true),
            .remainIdleForXCTest
        )
    }

    func testRuntimeGuardTerminatesDetachedTestHost() {
        XCTAssertEqual(
            AppRuntimeGuard.lifecycleDisposition(isXCTestLoaded: false, isTestHostBuild: true),
            .terminateDetachedTestHost
        )
    }

    func testRuntimeGuardRunsNormalBuildOutsideXCTest() {
        XCTAssertEqual(
            AppRuntimeGuard.lifecycleDisposition(isXCTestLoaded: false, isTestHostBuild: false),
            .run
        )
    }

    func testDemoFlagsSelectAnIsolatedLaunchMode() {
        XCTAssertTrue(
            AppLaunchMode(arguments: ["GlossPop", "--demo-card"]).isDemo
        )
        XCTAssertTrue(
            AppLaunchMode(arguments: ["GlossPop", "--demo-vocabulary-export"]).isDemo
        )
        XCTAssertFalse(
            AppLaunchMode(arguments: ["GlossPop", "--dark"]).isDemo
        )
        XCTAssertFalse(
            AppLaunchMode(arguments: ["GlossPop", "--demo-action-error"]).isDemo
        )
        XCTAssertFalse(
            AppLaunchMode(arguments: ["GlossPop", "--demo-expanded"]).isDemo
        )
        XCTAssertFalse(
            AppLaunchMode(arguments: ["GlossPop", "--demo-typo"]).isDemo
        )
        XCTAssertTrue(
            AppLaunchMode(arguments: ["GlossPop", "--demo-vocabulary-recovery"]).isDemo
        )
        for demo in SettingsAssessmentDemo.allCases {
            XCTAssertTrue(
                AppLaunchMode(arguments: ["GlossPop", demo.rawValue]).isDemo,
                "\(demo.rawValue) must stay isolated from production settings"
            )
        }
        XCTAssertFalse(
            AppLaunchMode(arguments: ["GlossPop"]).isDemo
        )
    }

    func testSettingsSnapshotAcceptsEverySettingsDemoInEitherFlagOrder() {
        let path = "settings output.png"
        let snapshot = ["--settings-snapshot", path]
        for demo in SettingsAssessmentDemo.allCases {
            for flags in [[demo.rawValue] + snapshot, snapshot + [demo.rawValue]] {
                let launch = AppLaunchMode(arguments: ["GlossPop"] + flags)
                XCTAssertEqual(launch.settingsDemo, demo)
                XCTAssertEqual(launch.settingsSnapshotPath, path)
                XCTAssertNil(launch.settingsSnapshotError)
                XCTAssertTrue(launch.isDemo)
            }
        }
    }

    func testSettingsDemoWithoutSnapshotHasNoOutputPath() {
        let launch = AppLaunchMode(arguments: ["GlossPop", SettingsAssessmentDemo.compatible.rawValue])
        XCTAssertEqual(launch.settingsDemo, .compatible)
        XCTAssertNil(launch.settingsSnapshotPath)
        XCTAssertNil(launch.settingsSnapshotError)
        XCTAssertTrue(launch.isDemo)
    }

    func testSettingsSnapshotRefusesMissingOrBlankPaths() {
        for flags in [[], [""], [" \t"], ["--dark"], ["-"]] {
            let launch = AppLaunchMode(
                arguments: ["GlossPop", SettingsAssessmentDemo.compatible.rawValue, "--settings-snapshot"] + flags
            )
            XCTAssertNil(launch.settingsSnapshotPath)
            XCTAssertEqual(launch.settingsSnapshotError, "--settings-snapshot requires a PNG path.")
        }
    }

    func testSettingsSnapshotRefusesLaunchWithoutAKnownSettingsDemo() {
        for flags in [[], ["--demo-card"], ["--demo-settings-unknown"]] {
            let launch = AppLaunchMode(arguments: ["GlossPop", "--settings-snapshot", "settings.png"] + flags)
            XCTAssertNil(launch.settingsDemo)
            XCTAssertNil(launch.settingsSnapshotPath)
            XCTAssertEqual(launch.settingsSnapshotError, "--settings-snapshot requires a --demo-settings-* flag.")
        }
    }

    func testSpeechIsMutedOnlyWhenTheFlagIsPresent() {
        XCTAssertFalse(AppLaunchMode(arguments: ["GlossPop"]).mutesSpeech)
        XCTAssertFalse(AppLaunchMode(arguments: ["GlossPop", "--demo-sentence"]).mutesSpeech)

        let muteOnly = AppLaunchMode(arguments: ["GlossPop", "--mute-speech"])
        XCTAssertTrue(muteOnly.mutesSpeech)
        XCTAssertFalse(muteOnly.isDemo)

        let mutedDemo = AppLaunchMode(arguments: ["GlossPop", "--demo-word", "record", "--mute-speech"])
        XCTAssertTrue(mutedDemo.mutesSpeech)
        XCTAssertTrue(mutedDemo.isDemo)
    }

    func testDemoWordIsAbsentWithoutTheFlag() {
        XCTAssertNil(AppLaunchMode(arguments: ["GlossPop", "record"]).demoWord)
    }

    func testDemoWordWithoutAValueKeepsTheLaunchIsolated() {
        let launch = AppLaunchMode(arguments: ["GlossPop", "--demo-word"])
        XCTAssertNil(launch.demoWord)
        XCTAssertTrue(launch.isDemo)
    }

    func testDemoWordIgnoresEmptyAndBlankValues() {
        XCTAssertNil(AppLaunchMode(arguments: ["GlossPop", "--demo-word", ""]).demoWord)
        XCTAssertNil(AppLaunchMode(arguments: ["GlossPop", "--demo-word", " \t"]).demoWord)
    }

    func testDemoWordDoesNotConsumeAnotherFlagAsItsValue() {
        let launch = AppLaunchMode(arguments: ["GlossPop", "--demo-word", "--mute-speech"])
        XCTAssertNil(launch.demoWord)
        XCTAssertTrue(launch.mutesSpeech)
    }

    func testDemoWordReadsItsValue() {
        let launch = AppLaunchMode(arguments: ["GlossPop", "--demo-word", "record"])
        XCTAssertEqual(launch.demoWord, "record")
        XCTAssertTrue(launch.isDemo)
    }

    func testDemoWordPreservesSpacesInASingleArgument() {
        let launch = AppLaunchMode(arguments: ["GlossPop", "--demo-word", "ice cream"])
        XCTAssertEqual(launch.demoWord, "ice cream")
    }

    func testDemoWordUsesOnlyTheSystemDictionaryForEverySavedMode() {
        let demo = AppLaunchMode(arguments: ["GlossPop", "--demo-word", "record"])
        let normal = AppLaunchMode(arguments: ["GlossPop", "--mute-speech"])
        for mode in DictionaryMode.allCases {
            XCTAssertEqual(demo.wordDictionaryMode(saved: mode), .offline)
            XCTAssertEqual(normal.wordDictionaryMode(saved: mode), mode)
        }
        XCTAssertFalse(demo.allowsAIWordLookup)
        XCTAssertTrue(normal.allowsAIWordLookup)
    }

    func testDemoWordKeepsLookupsOnWordAndPhraseCards() {
        let demo = AppLaunchMode(arguments: ["GlossPop", "--demo-word", "record"])
        let normal = AppLaunchMode(arguments: ["GlossPop"])
        XCTAssertEqual(demo.selectionKind(classifiedAs: .word), .word)
        XCTAssertEqual(demo.selectionKind(classifiedAs: .phrase), .phrase)
        XCTAssertEqual(demo.selectionKind(classifiedAs: .sentence), .phrase)
        XCTAssertEqual(normal.selectionKind(classifiedAs: .sentence), .sentence)
    }

    func testLocalModelSettingsDemoAcceptsASnapshotPathInEitherFlagOrder() {
        let demo = ["--demo-settings-local-model"]
        let snapshot = ["--settings-snapshot", "local settings.png"]
        for arguments in [demo, demo + snapshot, snapshot + demo] {
            let launch = AppLaunchMode(arguments: ["GlossPop"] + arguments)
            XCTAssertEqual(launch.settingsDemo, .localModel)
            XCTAssertTrue(launch.isDemo)
            XCTAssertNil(launch.settingsSnapshotError)
            XCTAssertEqual(launch.settingsSnapshotPath, arguments == demo ? nil : snapshot[1])
            XCTAssertNil(launch.demoLocalModelPath)
        }
    }

    func testDemoTranslationForcesAnIsolatedOfflineSentence() {
        let launch = AppLaunchMode(arguments: ["GlossPop", "--demo-translate", "  Good morning.  "])
        XCTAssertEqual(launch.demoTranslation, "  Good morning.  ")
        XCTAssertNil(launch.demoTranslationReportDirectory)
        XCTAssertNil(launch.demoTranslationError)
        XCTAssertTrue(launch.isDemo)
        XCTAssertTrue(launch.mutesSpeech)
        XCTAssertFalse(launch.allowsAIWordLookup)
        XCTAssertEqual(launch.selectionKind(classifiedAs: .word), .sentence)
        XCTAssertEqual(launch.selectionKind(classifiedAs: .phrase), .sentence)
        XCTAssertEqual(launch.sentenceTranslationPlan(saved: .modelOnly), .instantOnly)
    }

    func testDemoTranslationReportAcceptsADirectoryInEitherFlagOrder() {
        let source = ["--demo-translate", "The bus runs every ten minutes."]
        let report = ["--demo-translate-report", "card output"]
        for flags in [source + report, report + source] {
            let launch = AppLaunchMode(arguments: ["GlossPop"] + flags)
            XCTAssertEqual(launch.demoTranslation, source[1])
            XCTAssertEqual(launch.demoTranslationReportDirectory, report[1])
            XCTAssertNil(launch.demoTranslationError)
            XCTAssertTrue(launch.isDemo)
        }
    }

    func testDemoTranslationSelectsTheEngineAndTargetFromTheArguments() {
        let system = AppLaunchMode(arguments: ["GlossPop", "--demo-translate", "Hello", "--demo-target", "fr"])
        XCTAssertEqual(system.demoTranslationEngine, .macOS)
        XCTAssertEqual(system.demoTarget, "fr")
        XCTAssertEqual(system.demoTranslationReportTimeout, .seconds(30))

        let local = AppLaunchMode(arguments: [
            "GlossPop", "--demo-llama-server", "server directory/llama-server",
            "--demo-translate", "Hello", "--demo-local-model", "model directory/translation.gguf",
            "--demo-target", "yue",
        ])
        XCTAssertNil(local.demoTranslationError)
        XCTAssertEqual(local.demoTranslationEngine, .localModel)
        XCTAssertEqual(local.demoTarget, "yue")
        XCTAssertEqual(local.demoLocalModelPath, "model directory/translation.gguf")
        XCTAssertEqual(local.demoLlamaServerPath, "server directory/llama-server")
        XCTAssertEqual(local.demoTranslationReportTimeout, .seconds(60))
        XCTAssertEqual(local.sentenceTranslationPlan(saved: .modelOnly), .instantOnly)
    }

    func testDemoReportsDisableDismissalMonitoringForBothEngines() {
        let demo = ["GlossPop", "--demo-translate", "Hello"]
        let local = ["--demo-local-model", "translation.gguf"]
        let report = ["--demo-translate-report", "card output"]

        XCTAssertFalse(AppLaunchMode(arguments: demo + local + report).monitorsPanelDismissal)
        XCTAssertFalse(AppLaunchMode(arguments: demo + report).monitorsPanelDismissal)
        XCTAssertTrue(AppLaunchMode(arguments: demo + local).monitorsPanelDismissal)
        XCTAssertTrue(AppLaunchMode(arguments: demo).monitorsPanelDismissal)
        XCTAssertTrue(AppLaunchMode(arguments: ["GlossPop"]).monitorsPanelDismissal)
    }

    func testDemoTranslationRefusesIncompleteLocalAndTargetArguments() {
        for (flag, requirement) in [
            ("--demo-local-model", "a GGUF path"),
            ("--demo-llama-server", "an executable path"),
            ("--demo-target", "a language code"),
        ] {
            for missing in [[], [""], [" "], ["--dark"], ["-"]] {
                let launch = AppLaunchMode(arguments: ["GlossPop", "--demo-translate", "Hello", flag] + missing)
                XCTAssertEqual(launch.demoTranslationError, "\(flag) requires \(requirement).")
            }
            let standalone = AppLaunchMode(arguments: ["GlossPop", flag, "value"])
            XCTAssertTrue(standalone.isDemo)
            XCTAssertEqual(standalone.demoTranslationError, "\(flag) requires --demo-translate <text>.")
        }
        let launch = AppLaunchMode(arguments: [
            "GlossPop", "--demo-translate", "Hello", "--demo-llama-server", "llama-server",
        ])
        XCTAssertEqual(launch.demoTranslationError, "--demo-llama-server requires --demo-local-model <path>.")
    }

    func testDemoTranslationRefusesMissingOrBlankText() {
        for flags in [[], [""], [" \t"], ["--dark"]] {
            let launch = AppLaunchMode(arguments: ["GlossPop", "--demo-translate"] + flags)
            XCTAssertNil(launch.demoTranslation)
            XCTAssertEqual(launch.demoTranslationError, "--demo-translate requires source text.")
            XCTAssertTrue(launch.isDemo)
        }
    }

    func testDemoTranslationReportRefusesMissingDirectoryOrMissingTranslationFlag() {
        for flags in [[], [""], [" \t"], ["--dark"], ["-"]] {
            let launch = AppLaunchMode(arguments: ["GlossPop", "--demo-translate", "Hello", "--demo-translate-report"] + flags)
            XCTAssertNil(launch.demoTranslationReportDirectory)
            XCTAssertEqual(launch.demoTranslationError, "--demo-translate-report requires an output directory.")
            XCTAssertTrue(launch.isDemo)
        }
        let launch = AppLaunchMode(arguments: ["GlossPop", "--demo-translate-report", "card output"])
        XCTAssertEqual(launch.demoTranslationError, "--demo-translate-report requires --demo-translate <text>.")
        XCTAssertTrue(launch.isDemo)
    }

    func testExistingDemosKeepTheirSentencePlan() {
        for flag in ["--demo-word", "--demo-sentence", "--demo-card"] {
            let launch = AppLaunchMode(arguments: ["GlossPop", flag])
            XCTAssertNil(launch.demoTranslation)
            XCTAssertEqual(launch.sentenceTranslationPlan(saved: .offlineOnly), .modelOnly)
        }
        let normal = AppLaunchMode(arguments: ["GlossPop"])
        XCTAssertEqual(normal.sentenceTranslationPlan(saved: .instantFirst), .concurrent)
    }

    func testTokenLayoutMeasurementParsesAnIsolatedLaunchWithAnOutputDirectory() {
        let launch = AppLaunchMode(arguments: ["GlossPop", "--measure-token-layout", "card output"])
        XCTAssertEqual(launch.tokenLayoutMeasurementDirectory, "card output")
        XCTAssertFalse(launch.refusesTokenLayoutMeasurement)
        XCTAssertTrue(launch.isDemo)
        XCTAssertTrue(launch.mutesSpeech)
        XCTAssertFalse(launch.allowsSentenceAutoRead)
        XCTAssertFalse(launch.monitorsPanelDismissal)

        let normal = AppLaunchMode(arguments: ["GlossPop"])
        XCTAssertNil(normal.tokenLayoutMeasurementDirectory)
        XCTAssertFalse(normal.refusesTokenLayoutMeasurement)
    }

    func testDemoWindowIsIsolatedAndItsSnapshotNeedsAPath() {
        let empty = AppLaunchMode(arguments: ["GlossPop", "--demo-window"])
        XCTAssertEqual(empty.demoWindow, "")
        XCTAssertTrue(empty.isDemo)
        let filled = AppLaunchMode(arguments: ["GlossPop", "--demo-window", "hedge", "--window-snapshot", "w.png"])
        XCTAssertEqual(filled.demoWindow, "hedge")
        XCTAssertEqual(filled.windowSnapshotPath, "w.png")
        XCTAssertNil(filled.windowSnapshotError)
        XCTAssertFalse(filled.allowsAIWordLookup)
        XCTAssertEqual(filled.sentenceTranslationPlan(saved: .modelOnly), .instantOnly)
        XCTAssertNil(AppLaunchMode(arguments: ["GlossPop"]).demoWindow)
        XCTAssertNotNil(AppLaunchMode(arguments: ["GlossPop", "--demo-window", "--window-snapshot"]).windowSnapshotError)
        XCTAssertNotNil(AppLaunchMode(arguments: ["GlossPop", "--window-snapshot", "w.png"]).windowSnapshotError)
    }

    func testTokenLayoutMeasurementRefusesAMissingBlankOrFlagLikeDirectory() {
        for arguments in [[], [""], [" \t"], ["--dark"], ["-"]] {
            let launch = AppLaunchMode(arguments: ["GlossPop", "--measure-token-layout"] + arguments)
            XCTAssertNil(launch.tokenLayoutMeasurementDirectory)
            XCTAssertTrue(launch.refusesTokenLayoutMeasurement)
            XCTAssertFalse(launch.allowsSentenceAutoRead)
        }
    }

    @MainActor
    func testUnmutedUtteranceKeepsItsOriginalVolume() {
        let input = SpeechUtteranceInput(
            text: "colour", transcription: nil, accent: .british, voice: englishVoice,
            trustsTranscriptions: false
        )
        let build = AppDelegate.speechUtteranceBuilder(muted: false)
        XCTAssertEqual(build(input).volume, SpeechUtteranceFactory.utterance(for: input).volume)
    }

    @MainActor
    func testDemoSentenceOffersSourceSpeechWhenVoicesArriveAndMutedPlaybackReportsRanges() async throws {
        let synthesiser = FakeSpeechSynthesiser()
        let voice = englishVoice
        let launch = AppLaunchMode(arguments: ["GlossPop", "--demo-sentence", "--mute-speech"])
        let speech = SpeechController<CardSpeechID>(
            synthesiser: synthesiser,
            voiceLoader: { [voice] },
            preferences: { SpeechPreferences(accent: .british, rate: .normal) },
            makeUtterance: AppDelegate.speechUtteranceBuilder(muted: launch.mutesSpeech),
            calibrator: IPACalibrator(renderer: FakeSampleRenderer { _, _ in nil }),
            notificationCenter: NotificationCenter()
        )
        let model = PanelModel(compact: false)
        model.speech = speech
        _ = AppDelegate.prepareDemoSentence(in: model)
        let context = try XCTUnwrap(model.context)
        let passage = try XCTUnwrap(model.passageRequest)
        XCTAssertEqual(passage.id, .passage(card: context.cardID, side: .source))
        XCTAssertEqual(passage.text, context.source)
        XCTAssertNil(model.tokenisedSide)
        XCTAssertFalse(speech.canSpeak(language: passage.language))

        await speech.loadVoices().value
        for calibration in speech.latestCalibrations { _ = await calibration.value }

        XCTAssertTrue(speech.canSpeak(language: passage.language))
        let source = try XCTUnwrap(model.tokenisedSide)
        XCTAssertEqual(source.side, .source)
        XCTAssertEqual(source.text, passage.text)
        let run = try XCTUnwrap(source.runs.firstIndex { $0.kind == .word })
        let word = source.runs[run]
        let tap = try XCTUnwrap(SentenceSpeech.tokenRequest(
            cardID: context.cardID, side: source, run: run, accent: .british, reading: nil
        ))
        XCTAssertEqual(tap.text, word.text)

        XCTAssertTrue(synthesiser.spoken.isEmpty)
        speech.toggle(passage)
        let spoken = try XCTUnwrap(synthesiser.last)
        XCTAssertEqual(spoken.utterance.volume, 0)
        XCTAssertEqual(spoken.utterance.speechString, passage.text)
        XCTAssertEqual(speech.state, .speaking(id: passage.id, range: nil))

        synthesiser.send(.willSpeak(spoken.token, NSRange(word.range, in: passage.text)))
        XCTAssertEqual(speech.state, .speaking(id: passage.id, range: word.range))
        synthesiser.send(.finished(spoken.token))
        XCTAssertEqual(speech.state, .idle)
    }
}
