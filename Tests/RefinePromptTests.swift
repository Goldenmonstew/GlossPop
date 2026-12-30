import XCTest
@testable import GlossPop

final class RefinePromptTests: XCTestCase {
    func testEmptyDraftUsesDirectTranslationInstructions() {
        let messages = RefinePrompt.messages(
            source: "hello", draft: "", targetCode: "ja",
            customSystem: "", customUser: "")

        XCTAssertEqual(messages.first, ["role": "system", "content": """
        You are a professional translator. Translate the source text accurately, naturally, and idiomatically \
        into the target language. Output ONLY the translation — no notes, no quotes, no labels. The source is \
        plain text, and so is your reply: add no Markdown or other formatting that the source does not have.
        """])
        XCTAssertEqual(messages.last, [
            "role": "user", "content": "Translate the following text into ja. Output ONLY the translation.\n\nhello",
        ])
    }

    func testNonEmptyDraftKeepsRevisionInstructions() {
        let messages = RefinePrompt.messages(
            source: "hello", draft: "bonjour", targetCode: "fr",
            customSystem: "", customUser: "")

        XCTAssertEqual(messages.first, ["role": "system", "content": """
        You are a professional translator. Improve the draft translation so it is accurate, natural, and \
        idiomatic in the target language. Output ONLY the improved translation — no notes, no quotes, no labels.
        """])
        XCTAssertEqual(messages.last?["content"], """
        Target language: fr

        Source:
        hello

        Draft translation:
        bonjour

        Improved translation:
        """)
    }

    func testCustomSystemPromptOverridesBuiltInInstructions() {
        for draft in ["", "bonjour"] {
            let messages = RefinePrompt.messages(
                source: "hello", draft: draft, targetCode: "fr",
                customSystem: "Translate $text into $target in a formal register", customUser: " \n ")

            XCTAssertEqual(messages, [
                ["role": "system", "content": "Translate hello into fr in a formal register"],
                ["role": "user", "content": "hello"],
            ])
        }
    }

    func testTargetSubstitutedBeforeTextSoSourceLiteralSurvives() {
        // Source contains a literal "$target" — it must NOT be rewritten by the $target substitution.
        let msgs = RefinePrompt.messages(
            source: "set $target in Makefile", draft: "", targetCode: "zh-Hans",
            customSystem: "", customUser: "Translate to $target: $text")
        let user = msgs.last?["content"] ?? ""
        XCTAssertTrue(user.contains("Translate to zh-Hans:"), "template $target should be filled")
        XCTAssertTrue(user.contains("set $target in Makefile"), "source's literal $target must survive")
    }

    func testWhitespaceOnlyCustomPromptFallsBackToBuiltin() {
        let msgs = RefinePrompt.messages(
            source: "hello", draft: "", targetCode: "zh-Hans",
            customSystem: "   \n ", customUser: "")
        XCTAssertEqual(msgs.first?["content"], RefinePrompt.system(draft: ""))
        XCTAssertEqual(msgs.count, 2)
    }

    func testCustomUserOnlyOmitsSystemMessage() {
        let msgs = RefinePrompt.messages(
            source: "hi", draft: "", targetCode: "ja",
            customSystem: "", customUser: "翻译成 $target:$text")
        XCTAssertEqual(msgs.count, 1)
        XCTAssertEqual(msgs.first?["role"], "user")
        XCTAssertEqual(msgs.first?["content"], "翻译成 ja:hi")
    }

    func testExpandedResultIsCappedWhenTemplateRepeatsText() {
        let big = String(repeating: "a", count: 50_000)
        let msgs = RefinePrompt.messages(
            source: big, draft: "", targetCode: "en",
            customSystem: "", customUser: "$text $text $text")
        let user = msgs.last?["content"] ?? ""
        XCTAssertLessThanOrEqual(user.count, RefinePrompt.maxSourceChars + 4000)
    }
}
