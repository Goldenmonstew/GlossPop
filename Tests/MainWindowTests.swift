import AppKit
import XCTest
@testable import GlossPop

/// Drives the window with events and notifications handed to it directly and a clipboard of its own, so
/// nothing is typed or copied on this Mac and the window never takes the keyboard.
@MainActor
final class MainWindowTests: XCTestCase {
    private final class FixedSuggestions: LookUpSuggestionSource {
        var corrections: [String: [String]] = [:]
        func completions(of prefix: String, language: String) -> [String] { ["\(prefix)ward", "\(prefix)wardly"] }
        func corrections(of word: String, language: String) -> [String]? { corrections[word] }
        func headwords(startingWith prefix: String) -> [String] { [] }
    }

    /// "danke" is right in German, "accomodate" in Italian; the Norwegian checker accepts anything.
    private final class LanguageCheckers: LookUpSuggestionSource {
        func completions(of prefix: String, language: String) -> [String] { [] }
        func corrections(of word: String, language: String) -> [String]? {
            switch (language, word) {
            case ("de", "danke"), ("it", "accomodate"), ("nb", _): nil
            case ("en", "danke"): ["dank"]
            case ("en", "accomodate"): ["accommodate"]
            case ("en", "beleive"): ["believe"]
            default: []
            }
        }
        func headwords(startingWith prefix: String) -> [String] { [] }
    }

    private var pasteboard: NSPasteboard!
    private var controller: MainWindowController!
    private var lookedUp: [String] = []
    private var recents: [String] = []
    private var isOn = true

    private final class Card: ResultSurface {
        let model = PanelModel(compact: false)
        var isVisible = true
        func present() {}
        func refresh() {}
        func refreshWhileStreaming() {}
        func dismiss() {}
    }

    private func makeServices(
        arguments: [String] = ["--demo-window"], synthesiser: FakeSpeechSynthesiser = FakeSpeechSynthesiser(),
        voices: [SpeechVoice] = []
    ) -> TranslationServices {
        TranslationServices(
            launchMode: AppLaunchMode(arguments: ["GlossPop"] + arguments),
            speech: SpeechController(
                synthesiser: synthesiser, voiceLoader: { voices },
                preferences: { SpeechPreferences(accent: .british, rate: .normal) },
                calibrator: SilentSampleRenderer.isolatedCalibrator(), notificationCenter: NotificationCenter()
            ),
            vocabularyStore: .transient(), openSettings: {}
        )
    }

    override func setUp() async throws {
        lookedUp = []; recents = ["尴尬", "give up"]; isOn = true
        pasteboard = NSPasteboard.withUniqueName()
        controller = MainWindowController(
            services: makeServices(), copiedText: CopiedText(pasteboard: pasteboard),
            looksUpCopiedText: { [unowned self] in isOn }, frameAutosaveName: nil
        )
        controller.input.suggestionSource = FixedSuggestions()
        controller.input.languages = { ["en"] }
        controller.input.recents = { [unowned self] in recents.map { LookUpSuggestion(text: $0, kind: .recent) } }
        controller.input.onSubmit = { [unowned self] in lookedUp.append($0); recents.insert($0, at: 0) }
        controller.show(takesKeyboard: false)
        try await settle()
    }

    override func tearDown() async throws {
        controller.window?.close()
        controller = nil
        pasteboard.releaseGlobally()
    }

    private func settle() async throws { try await Task.sleep(for: .milliseconds(250)) }
    private func comeBack() async throws {
        controller.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification))
        try await settle()
    }
    private func leave() { controller.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification)) }
    private func copy(_ text: String) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }
    private func editor() throws -> NSTextView {
        try XCTUnwrap(controller.input.editor, "the field should have the insertion point")
    }
    private func type(_ text: String) async throws {
        try editor().insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
        try await settle()
    }
    private func press(_ code: UInt16, _ characters: String) throws {
        let window = try XCTUnwrap(controller.window)
        let event = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
            context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code
        ))
        if !controller.handlesKey(event) { window.sendEvent(event) }
    }
    /// The view behind the page's widest selectable text.
    private func pageText() throws -> NSView {
        var texts: [NSView] = []
        func collect(_ view: NSView) {
            if view.responds(to: #selector(NSText.copy(_:))), !(view is NSText), view.acceptsFirstResponder { texts.append(view) }
            view.subviews.forEach(collect)
        }
        collect(try XCTUnwrap(controller.window?.contentView))
        return try XCTUnwrap(texts.max { $0.frame.width < $1.frame.width }, "the page's text can be selected")
    }
    private var listed: [String] { controller.input.model.suggestions.map(\.text) }

    // MARK: Copied text

    /// The services the window and the card share look up a phrasal verb or a compound the Mac's dictionary knows
    /// as a phrase, not as a sentence to translate.
    func testATermTheDictionaryKnowsIsClassifiedAsAPhrase() throws {
        try XCTSkipUnless(SystemDictionary.isTerm("check-in") && SystemDictionary.isTerm("give up"),
                          "No English dictionary with these terms on this Mac.")
        let services = makeServices()
        services.asksAIOnMiss = { false }
        XCTAssertEqual(services.classify("give up").kind, .sentence, "without the AI dictionary only a translation helps")
        services.asksAIOnMiss = { true }
        XCTAssertEqual(services.classify("give up").kind, .phrase)
        XCTAssertEqual(services.classify("check-in").kind, .phrase)
        XCTAssertEqual(services.classify("check-in").sourceCode, "en")
        XCTAssertEqual(services.classify("Come here").kind, .sentence)
    }

    /// "danke" is right in German, whatever the English checker makes of it.
    func testAWordRightInTheLanguageItWasRecognisedAsGetsNoSuggestions() {
        let services = controller.flow.services
        services.spellingLanguages = { ["en"] }
        let checkers = LanguageCheckers()
        services.suggestionSource = checkers
        XCTAssertEqual(controller.flow.spellingSuggestions(for: "danke", kind: .word, sourceLanguage: "de"), [])
        XCTAssertEqual(controller.flow.spellingSuggestions(for: "danke", kind: .word, sourceLanguage: "auto"), ["dank"])
        for (word, language, confidence, isCertain) in [
            ("danke", "de", 0.96, true), ("accomodate", "it", 0.94, false), ("beleive", "nb", 0.96, false), ("danke", "fr", 0.99, false),
        ] {
            XCTAssertEqual(
                LookUpSuggestions.isCertainly(word, in: language, source: checkers, confidence: { _, _ in confidence }), isCertain, word
            )
        }
    }

    func testTextCopiedElsewhereIsLookedUpOnComingBack() async throws {
        leave()
        copy("hedging")
        try await comeBack()
        XCTAssertEqual(lookedUp, ["hedging"])
        XCTAssertEqual(try editor().string, "hedging")
        XCTAssertEqual(try editor().selectedRange().length, 7, "typing replaces it")

        leave()
        try await comeBack()
        XCTAssertEqual(lookedUp, ["hedging"], "nothing new was copied")

        leave()
        copy("尴尬")
        try await comeBack()
        XCTAssertEqual(lookedUp, ["hedging", "尴尬"])
    }

    func testPassagesOfSeveralLinesDoNotCountAsTypingAfterwards() async throws {
        let passages = [
            "The first line.\nThe second line.", "Windows line.\r\nAnother one.", "A\ttab and  two spaces.",
            "第一段。\n\n第二段。", "Line separator\u{2028}here.", String(repeating: "A long sentence goes on. ", count: 120),
        ]
        for passage in passages {
            leave()
            copy(passage)
            try await comeBack()
            XCTAssertEqual(lookedUp.last, LookUpPolicy.query(passage))
            XCTAssertFalse(controller.input.hasUnsentText, passage.debugDescription)
        }
        XCTAssertEqual(lookedUp.count, passages.count)
    }

    func testNothingIsReadWhileTheSettingIsOff() async throws {
        isOn = false
        leave()
        copy("hedging")
        try await comeBack()
        XCTAssertEqual(lookedUp, [])
        XCTAssertEqual(controller.input.model.text, "")
    }

    func testTurningItOnInSettingsDoesNotReadBehindThem() async throws {
        copy("hedging")
        controller.turnedOnCopiedText()   // this window does not have the keyboard
        try await settle()
        XCTAssertEqual(lookedUp, [])
        try await comeBack()
        XCTAssertEqual(lookedUp, ["hedging"])
    }

    func testUnsentTypingIsNeverReplaced() async throws {
        try await type("half a sentence")
        leave()
        copy("hedging")
        try await comeBack()
        XCTAssertEqual(lookedUp, [])
        XCTAssertEqual(try editor().string, "half a sentence")
        XCTAssertEqual(try editor().selectedRange().length, 0, "the next key must not wipe it")

        try press(36, "\r")
        try await settle()
        leave()
        try await comeBack()
        XCTAssertEqual(lookedUp, ["half a sentence"], "the skipped copy does not come up later")
    }

    func testTextCopiedInTheWindowIsNotLookedUp() async throws {
        try await comeBack()
        copy("from the page")
        leave()
        try await comeBack()
        XCTAssertEqual(lookedUp, [])
    }

    func testTheClosedWindowStartsAfreshWithWhatWasCopiedSince() async throws {
        leave()
        copy("first")
        try await comeBack()
        leave()
        controller.window?.close()
        XCTAssertEqual(controller.input.model.text, "")
        XCTAssertFalse(controller.model.hasContent)
        copy("second")
        controller.show(takesKeyboard: false)
        try await comeBack()
        XCTAssertEqual(lookedUp, ["first", "second"])
        try await type("third")
        XCTAssertEqual(try editor().string, "third", "the field has the keyboard again")
    }

    func testComingBackPutsTheInsertionPointInTheField() async throws {
        controller.flow.present(instant: "The quick brown fox", subtitle: "")
        try await settle()
        let window = try XCTUnwrap(controller.window)
        XCTAssertTrue(window.makeFirstResponder(try pageText()))
        try await settle()
        XCTAssertNil(controller.input.editor)
        leave()
        try await comeBack()
        try await type("awk")
        XCTAssertEqual(try editor().string, "awk")
    }

    // MARK: Typing

    func testReturnLooksUpAndLeavesTheTextReadyToBeReplaced() async throws {
        try await type("awk")
        XCTAssertEqual(listed, ["awkward", "awkwardly"])
        try press(36, "\r")
        try await settle()
        XCTAssertEqual(lookedUp, ["awk"])
        XCTAssertEqual(listed, ["awk", "尴尬", "give up"], "the recent look-ups are back, the new one first")
        XCTAssertEqual(controller.input.model.submitted, "awk")
        try await type("x")
        XCTAssertEqual(try editor().string, "x")
    }

    func testArrowsReachTheListFromTheEndOfTheTextOnly() async throws {
        XCTAssertEqual(listed, ["尴尬", "give up"])
        try press(125, "\u{F701}")
        XCTAssertEqual(controller.input.model.selectedText, "尴尬")
        try press(126, "\u{F700}")
        XCTAssertNil(controller.input.model.selectedText)

        try await type("a sentence that is being written, with no completions to offer at all")
        XCTAssertEqual(listed, ["尴尬", "give up"])
        try editor().setSelectedRange(NSRange(location: 3, length: 0))
        try press(125, "\u{F701}")
        XCTAssertNil(controller.input.model.selectedText, "the arrow moves through the text")
        try editor().setSelectedRange(NSRange(location: try editor().string.utf16.count, length: 0))
        try press(125, "\u{F701}")
        try press(125, "\u{F701}")
        try press(36, "\r")
        try await settle()
        XCTAssertEqual(lookedUp, ["give up"])
    }

    func testEscapeSelectsTheTextAndKeepsTheWindow() async throws {
        try await type("awk")
        try press(125, "\u{F701}")
        XCTAssertEqual(controller.input.model.selectedText, "awkward")
        try press(53, "\u{1B}")
        XCTAssertEqual(try editor().string, "awk")
        XCTAssertEqual(try editor().selectedRange().length, 3)
        XCTAssertTrue(controller.isVisible)
        XCTAssertEqual(listed, ["尴尬", "give up"])
        try press(36, "\r")
        try await settle()
        XCTAssertEqual(lookedUp, ["awk"], "the choice made before Esc is gone")
    }

    func testEscapeIsTheCardsWhileItIsOnScreen() async throws {
        try await type("awk")
        controller.isCardVisible = { true }
        let window = try XCTUnwrap(controller.window)
        let escape = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
            context: nil, characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53
        ))
        XCTAssertFalse(controller.handlesKey(escape))
        controller.isCardVisible = { false }
        XCTAssertTrue(controller.handlesKey(escape))
    }

    func testKeysBelongToTheInputMethodWhileItComposes() async throws {
        copy("copied meanwhile")
        try editor().setMarkedText("gan ga", selectedRange: NSRange(location: 6, length: 0),
                                   replacementRange: NSRange(location: NSNotFound, length: 0))
        try await settle()
        try press(125, "\u{F701}")
        XCTAssertNil(controller.input.model.selectedText)
        controller.input.submit()
        try await comeBack()
        XCTAssertEqual(lookedUp, [])
        XCTAssertTrue(try editor().hasMarkedText())
    }

    // MARK: Selections in the window

    func testTheSelectionOnThePageIsReadWithoutTheClipboard() async throws {
        controller.flow.present(instant: "The quick brown fox", subtitle: "")
        try await settle()
        let window = try XCTUnwrap(controller.window)
        let page = try pageText()
        XCTAssertTrue(window.makeFirstResponder(page))
        XCTAssertNil(TextCapture.selection(in: window))
        let clipboard = NSPasteboard.general.changeCount
        page.perform(#selector(NSResponder.selectAll(_:)), with: nil)
        XCTAssertEqual(TextCapture.selection(in: window), "The quick brown fox")
        XCTAssertEqual(NSPasteboard.general.changeCount, clipboard)
    }

    func testTheSelectionInTheFieldIsReadButNotThatOfAPassword() async throws {
        try await type("give up now")
        let window = try XCTUnwrap(controller.window)
        XCTAssertNil(TextCapture.selection(in: window))
        try editor().setSelectedRange(NSRange(location: 0, length: 7))
        XCTAssertEqual(TextCapture.selection(in: window), "give up")

        let secret = NSSecureTextField(string: "hunter2")
        secret.frame = NSRect(x: 0, y: 0, width: 100, height: 20)
        window.contentView?.addSubview(secret)
        XCTAssertTrue(window.makeFirstResponder(secret))
        secret.selectText(nil)
        XCTAssertNil(TextCapture.selection(in: window))
        secret.removeFromSuperview()
    }

    // MARK: Two flows

    func testTheCardAndTheWindowDoNotDisturbEachOther() async throws {
        let services = makeServices()
        let card = Card()
        let cardFlow = TranslationFlow(surface: card, services: services)
        let window = MainWindowController(services: services, copiedText: CopiedText(pasteboard: pasteboard), frameAutosaveName: nil)

        window.flow.lookUp("xqzvw")   // a miss in any dictionary
        let request = window.flow.requestSeq
        cardFlow.lookUp("qqvzx")
        try await settle()
        XCTAssertEqual(window.flow.requestSeq, request)
        XCTAssertEqual(window.model.context?.source, "xqzvw")
        XCTAssertTrue(window.model.instant.contains("xqzvw"))
        XCTAssertTrue(card.model.instant.contains("qqvzx"))
        cardFlow.cancel()
        XCTAssertEqual(window.model.context?.source, "xqzvw", "closing the card leaves the page alone")
    }

    func testEachSurfaceStopsOnlyItsOwnSpeech() async throws {
        let synthesiser = FakeSpeechSynthesiser()
        let services = makeServices(synthesiser: synthesiser, voices: CardRenderAid.fixtureVoices)
        await services.speech.loadVoices().value
        let card = Card()
        card.model.speech = services.speech
        let cardFlow = TranslationFlow(surface: card, services: services)
        let window = MainWindowController(services: services, copiedText: CopiedText(pasteboard: pasteboard), frameAutosaveName: nil)

        let reading = PanelRequestContext(
            cardID: UUID(), source: "Read me out.", kind: .sentence, sourceLanguage: "en", targetLanguage: "zh-Hans"
        )
        window.model.beginCard(context: reading)
        let passage = try XCTUnwrap(window.model.passageRequest)
        XCTAssertTrue(services.speech.speak(passage))
        _ = cardFlow.begin()
        card.model.beginCard(context: nil)
        card.model.stopOwnSpeech()
        XCTAssertTrue(services.speech.isSpeaking(passage.id), "a card coming and going leaves the page's reading alone")
        _ = window.flow.begin()
        XCTAssertFalse(services.speech.isSpeaking(passage.id), "the page's next request ends it")
    }

    func testAHiddenSurfaceDoesNotSpeakByItself() async throws {
        let defaults = UserDefaults.standard, key = "speech.autoPlayWord"
        let saved = defaults.object(forKey: key)
        defaults.set(true, forKey: key)
        defer { defaults.set(saved, forKey: key) }
        let synthesiser = FakeSpeechSynthesiser()
        let services = makeServices(arguments: [], synthesiser: synthesiser, voices: CardRenderAid.fixtureVoices)
        await services.speech.loadVoices().value
        let card = Card()
        card.model.speech = services.speech
        let flow = TranslationFlow(surface: card, services: services)
        card.model.beginCard(context: PanelRequestContext(
            cardID: UUID(), source: "hedge", kind: .word, sourceLanguage: "en", targetLanguage: "zh-Hans"
        ))
        card.model.systemEntry = SystemDictionary.Entry(headword: "hedge", pronunciation: "", body: "noun", hasCJK: false)
        card.model.pronunciationGroups = []
        card.isVisible = false
        flow.autoPlayIfEligible()
        XCTAssertTrue(synthesiser.spoken.isEmpty)
        card.isVisible = true
        flow.autoPlayIfEligible()
        XCTAssertEqual(synthesiser.spoken.count, 1)
    }

    func testTheBookmarkFollowsTheVocabularyWhereverItChanges() async throws {
        let services = makeServices()
        let window = MainWindowController(services: services, copiedText: CopiedText(pasteboard: pasteboard), frameAutosaveName: nil)
        let pair = VocabularyLanguagePair(sourceLanguage: "en", targetLanguage: "zh-Hans")
        let draft = VocabularyDraft(
            term: "hedge", languagePair: pair,
            systemEntry: VocabularySystemSnapshot(SystemDictionary.Entry(headword: "hedge", pronunciation: "", body: "noun", hasCJK: false)),
            aiEntry: nil
        )
        window.model.vocabularyDraft = draft
        for _ in 1...2 {   // the observation has to start again after each change
            _ = try services.vocabularyStore.upsert(draft)
            try await settle()
            XCTAssertTrue(window.model.isVocabularySaved)
            _ = try services.vocabularyStore.remove(term: "hedge", languagePair: pair)
            try await settle()
            XCTAssertFalse(window.model.isVocabularySaved)
        }
    }

    func testAMisspeltWordOffersSpellingsThatAreLookedUpInTheField() async throws {
        let services = controller.flow.services
        let misspellings = FixedSuggestions()
        misspellings.corrections = ["xqzvw": ["quiz", "quaver"]]
        services.suggestionSource = misspellings
        services.spellingLanguages = { ["en"] }
        controller.flow.lookUp("xqzvw")   // a miss in any dictionary
        try await settle()
        XCTAssertEqual(controller.model.spellingSuggestions, ["quiz", "quaver"])
        XCTAssertTrue(controller.model.instant.contains("xqzvw"), "the card still says the word is missing")
        let card = try XCTUnwrap(controller.model.context?.cardID)
        controller.flow.handle(.lookUp(cardID: UUID(), text: "quaver"))
        XCTAssertEqual(lookedUp, [], "a spelling offered on an earlier card does nothing")
        controller.flow.handle(.lookUp(cardID: card, text: "quiz"))
        XCTAssertEqual(lookedUp, ["quiz"], "it goes through the field, as if typed")
        XCTAssertEqual(controller.input.model.text, "quiz")

        controller.flow.lookUp("hedge")
        try await settle()
        XCTAssertEqual(controller.model.spellingSuggestions, [], "a word the dictionary has gets none")
    }

    func testAClosedWindowLeavesNothingBehind() async throws {
        weak var released: MainWindowController?
        weak var flow: TranslationFlow?
        do {
            let window = MainWindowController(
                services: makeServices(), copiedText: CopiedText(pasteboard: pasteboard), frameAutosaveName: nil
            )
            window.show(takesKeyboard: false)
            window.flow.lookUp("xqzvw")
            try await settle()
            window.window?.close()
            released = window
            flow = window.flow
        }
        try await settle()
        XCTAssertNil(released)
        XCTAssertNil(flow)
    }
}
