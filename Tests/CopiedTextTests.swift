import AppKit
import XCTest
@testable import GlossPop

final class CopiedTextPolicyTests: XCTestCase {
    func testWordsPhrasesAndSentencesAreLookedUp() {
        for text in [
            "hedging", "well-known", "state-of-the-art", "jack-of-all-trades",
            "don’t", "students’", "’tis", "R&D", "e.g.", "naïve", "über", "Wait—what?",
            "JavaScript", "McDonald’s", "O’Reilly", "rhythm", "NASA",
            "give up", "It costs 25 dollars.", "Contact me at pat@example.com tomorrow", "See /usr/local/bin for more.",
            "Password: at least eight characters", "The token is missing.", "Basic understanding of physics", "密码：至少八位",
            "请访问https://example.com/docs了解详情", "如有问题请联系pat@example.com", "这个项目使用了Vue.js", "请访问我们的官网example.com",
            "Password: 8 characters minimum", "密码：8位以上", "The secret: patience",
            "尴尬", "我买了3个苹果，一共12元。", "我买了iPhone15和MacBook", "版本3.5", "東京タワー", "서울특별시", "привет",
        ] {
            XCTAssertEqual(CopiedTextPolicy.query(text), text)
        }
        // The marks a single word was copied with are not looked up with it.
        for (text, query) in [
            ("Hedging,", "Hedging"), ("hedging.", "hedging"), ("“serendipity”", "serendipity"), ("¿Qué?", "Qué"),
            ("(etc.).", "etc."), ("(e.g.,", "e.g."),
            // Abbreviations and compounds are spelt as the dictionary has them.
            ("U.S.A.", "USA"), ("Ph.D.", "PhD"), ("cost–benefit", "cost-benefit"),
        ] {
            XCTAssertEqual(CopiedTextPolicy.query(text), query)
        }
        XCTAssertEqual(CopiedTextPolicy.query("  two\nlines \n"), "two\nlines")
        let link = "Read https://example.com/d/\(String(repeating: "a1", count: 14))/edit before the state-of-the-art talk."
        XCTAssertEqual(CopiedTextPolicy.query(link), link)
    }

    func testWhatNobodyWouldLookUpIsSkipped() {
        for text in [
            "", " \n", "482913", "+44 20 7946 0958", "£12.50", "v1.4.1", "a1b2c3d4e5f6", "snake_case_name", "--help",
            "https://example.com/a", "https://zh.example.org/wiki/人工智能", "https://a.example\nhttps://b.example", "www.example.com",
            "example.com", "t.co", "x.ai", "pat@example.com", "mailto:pat@example.com", "/usr/local/bin", "/文档/报告", "~/notes", ".env",
            "report.pdf", "报告.pdf", "main.swift", "a.py", String(repeating: "a", count: 41),
            String(repeating: "word ", count: RefinePrompt.maxSourceChars / 5 + 1),
        ] {
            XCTAssertNil(CopiedTextPolicy.query(text), text)
        }
    }

    func testPasswordsAndKeysAreSkipped() {
        let key = String(repeating: "a1B", count: 10)
        for text in [
            "hokgAt-7zyhka-sywzaq", "hokgAt-zyhkab-sywzaq", "Passw0rd!", "correct#horse", "!MySecretPass!", "#AdminPass@", "xKjqPmRvLtNw",
            "xkjqpmrvltnw", "correct-horse-battery-staple", "password: hunter2", "Token = ab#cd", "密码：abc123",
            "{\"user\": \"pat\", \"password\": \"hunter2\"}", "密码：abc123，请妥善保管", "密码：hunter2（别外传）", "Passcode: 482913",
            "psql postgres://admin:hunter2@db.example.com/app",
            "DB_HOST=localhost\nDB_PASSWORD=hunter", "export TOKEN=\(key)", "Authorization: Basic dXNlcjpwYXNz",
            "Bearer \(key).\(key)", "the key is \"\(key)\", keep it", "key_\(key) pat@example.com",
            "-----BEGIN OPENSSH PRIVATE KEY-----\nabc\n-----END OPENSSH PRIVATE KEY-----",
        ] {
            XCTAssertNil(CopiedTextPolicy.query(text), text)
        }
    }
}

@MainActor
final class CopiedTextTests: XCTestCase {
    private var pasteboard: NSPasteboard!
    private var copied: CopiedText!

    override func setUp() async throws {
        pasteboard = NSPasteboard.withUniqueName()
        copied = CopiedText(pasteboard: pasteboard)
    }

    override func tearDown() async throws { pasteboard.releaseGlobally() }

    private func copy(_ text: String) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    func testEachCopyIsTakenOnceAndTheClipboardStaysAsItIs() {
        copy("before launch")
        let count = pasteboard.changeCount
        XCTAssertEqual(copied.takeNew(), "before launch")
        XCTAssertNil(copied.takeNew())
        XCTAssertEqual(pasteboard.changeCount, count)
        XCTAssertEqual(pasteboard.string(forType: .string), "before launch")

        copy("before launch")
        XCTAssertEqual(copied.takeNew(), "before launch", "copying the same text again asks for it again")
        copy("ours")
        copied.markSeen()
        XCTAssertNil(copied.takeNew())
    }

    func testTheHotkeyTakesOnlyWhatWasCopiedInTheAppInFront() {
        let center = NotificationCenter()
        func switchApp() { center.post(name: NSWorkspace.didActivateApplicationNotification, object: nil) }
        copy("before launch")
        copied = CopiedText(pasteboard: pasteboard)
        copied.followAppSwitches(center: center)
        XCTAssertNil(copied.takeCopiedInFrontApp())
        copy("here")
        XCTAssertEqual(copied.takeCopiedInFrontApp(), "here")
        XCTAssertNil(copied.takeCopiedInFrontApp(), "once for each copy")
        copy("ours")
        copied.markSeen()
        XCTAssertNil(copied.takeCopiedInFrontApp())
        copy("password: hunter2")
        XCTAssertNil(copied.takeCopiedInFrontApp())

        copy("in another app")
        switchApp()
        XCTAssertNil(copied.takeCopiedInFrontApp(), "it was copied for something else")
        switchApp()
        XCTAssertNil(copied.takeCopiedInFrontApp(), "nor does it count on the way back")
        XCTAssertEqual(copied.takeNew(), "in another app", "the window still looks it up")
        copy("in another app")
        XCTAssertEqual(copied.takeCopiedInFrontApp(), "in another app", "copying the same text here asks for it")
    }

    func testRestoringTheClipboardDoesNotMakeOldTextLookCopiedInTheAppInFront() {
        let center = NotificationCenter()
        copied.followAppSwitches(center: center)
        copy("in another app")
        center.post(name: NSWorkspace.didActivateApplicationNotification, object: nil)
        copied.ignoringChanges { copy("selection"); copy("in another app") }
        XCTAssertNil(copied.takeCopiedInFrontApp())
        let count = pasteboard.changeCount
        copy("late selection"); copy("in another app")
        copied.restoredAgain(after: count)
        XCTAssertNil(copied.takeCopiedInFrontApp())
    }

    func testTheCardSaysWhichAppItCannotRead() {
        XCTAssertTrue(CopiedText.note(appName: "Pages").contains("Pages"))
    }

    func testReadingASelectionThroughTheClipboardDoesNotMakeOldTextNew() {
        copy("old")
        copied.markSeen()
        XCTAssertEqual(copied.ignoringChanges { copy("selection"); copy("old"); return 7 }, 7)
        XCTAssertNil(copied.takeNew())

        copy("new")
        copied.ignoringChanges { copy("selection"); copy("new") }
        XCTAssertEqual(copied.takeNew(), "new", "a copy nobody has looked at yet stays new")
    }

    func testALateSecondRestorationDoesNotMakeOldTextNew() {
        copy("old")
        copied.markSeen()
        let count = pasteboard.changeCount
        copy("late selection"); copy("old")
        copied.restoredAgain(after: count)
        XCTAssertNil(copied.takeNew())

        copy("new")
        let unseen = pasteboard.changeCount
        copy("late selection"); copy("new")
        copied.restoredAgain(after: unseen)
        XCTAssertEqual(copied.takeNew(), "new")
    }

    func testTextCopiedInAnyOfGlossPopsWindowsIsNotNew() {
        let center = NotificationCenter()
        copied.followOwnWindows(center: center)
        func arrive() { center.post(name: NSWindow.didBecomeKeyNotification, object: nil) }
        func leave() { center.post(name: NSWindow.didResignKeyNotification, object: nil) }
        copy("elsewhere")
        arrive(); leave()
        XCTAssertEqual(copied.takeNew(), "elsewhere", "passing through Settings does not use up the copy")
        arrive()
        copy("in Settings or on the card")
        leave()
        XCTAssertNil(copied.takeNew())
        copy("elsewhere again")
        XCTAssertEqual(copied.takeNew(), "elsewhere again")
    }

    func testPrivateItemsAndFilesAreNotEvenRead() throws {
        final class Provider: NSObject, NSPasteboardItemDataProvider {
            var asked = 0
            func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
                asked += 1
                item.setString("secret phrase", forType: type)
            }
        }
        for type in ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType", "public.file-url"] {
            let provider = Provider()
            let item = NSPasteboardItem()
            item.setDataProvider(provider, forTypes: [.string])
            item.setString("", forType: NSPasteboard.PasteboardType(type))
            pasteboard.clearContents()
            pasteboard.writeObjects([item])
            XCTAssertNil(copied.takeNew(), type)
            XCTAssertEqual(provider.asked, 0, type)
            withExtendedLifetime(provider) {}
        }
        pasteboard.clearContents()
        XCTAssertNil(copied.takeNew(), "an empty clipboard")
    }
}
