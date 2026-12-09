import Testing
import UIKit

/// A text field stand-in: text before the cursor, plus the traits the engine reads.
final class FakeTextProxy: NSObject, UITextDocumentProxy {
    var text = ""
    var autocapitalizationType: UITextAutocapitalizationType = .sentences
    var autocorrectionType: UITextAutocorrectionType = .default
    var keyboardType: UIKeyboardType = .default
    var returnKeyType: UIReturnKeyType = .default
    var enablesReturnKeyAutomatically = false

    var documentContextBeforeInput: String? { text }
    var documentContextAfterInput: String? { nil }
    var selectedText: String? { nil }
    var documentInputMode: UITextInputMode? { nil }
    var documentIdentifier: UUID { UUID() }
    var hasText: Bool { !text.isEmpty }

    func insertText(_ string: String) { text += string }
    func deleteBackward() { if !text.isEmpty { text.removeLast() } }
    func adjustTextPosition(byCharacterOffset offset: Int) {}
    func setMarkedText(_ markedText: String, selectedRange: NSRange) {}
    func unmarkText() {}
}

@MainActor
struct TypingEngineTests {
    let proxy = FakeTextProxy()
    let engine: TypingEngine
    var clock = Date(timeIntervalSince1970: 0)

    init() {
        let proxy = proxy
        engine = TypingEngine { proxy }
        engine.corrector.persistsLearnedWords = false
        // Earlier runs (before learning could be turned off) may have taught the checker these.
        for word in ["teh", "Teh"] where UITextChecker.hasLearnedWord(word) { UITextChecker.unlearnWord(word) }
        engine.refresh()
    }

    /// Types letters (lowercase input; Shift applies), spaces as " ".
    func type(_ s: String) {
        for ch in s {
            switch ch {
            case " ": engine.typeSpace()
            default: engine.type(String(ch))
            }
        }
    }

    @Test func autoCapitalizesSentences() {
        type("hello. world")
        #expect(proxy.text == "Hello. World")
        engine.typeReturn()
        type("ok")
        #expect(proxy.text == "Hello. World\nOk")
    }

    @Test func noAutoCapWhenFieldSaysNone() {
        proxy.autocapitalizationType = .none
        engine.refresh()
        type("hello")
        #expect(proxy.text == "hello")
    }

    @Test func shiftIsOneShotAndDoubleTapLocks() {
        proxy.autocapitalizationType = .none
        engine.refresh()
        engine.tapShift()
        type("ab")
        #expect(proxy.text == "Ab")

        var t = Date()
        engine.now = { t }
        engine.tapShift()
        t += 0.2
        engine.tapShift()
        #expect(engine.shift == .locked)
        type("cd")
        #expect(proxy.text == "AbCD")
        t += 1
        engine.tapShift()
        #expect(engine.shift == .off)
    }

    @Test func doubleSpaceTypesPeriod() {
        var t = Date()
        engine.now = { t }
        type("hi")
        engine.typeSpace()
        t += 0.2
        engine.typeSpace()
        #expect(proxy.text == "Hi. ")
        #expect(engine.shift == .on)
    }

    @Test func slowDoubleSpaceKeepsTwoSpaces() {
        var t = Date()
        engine.now = { t }
        type("hi")
        engine.typeSpace()
        t += 2
        engine.typeSpace()
        #expect(proxy.text == "Hi  ")
    }

    @Test func autocorrectsOnSpaceAndDeleteUndoes() {
        type("i dont know teh")
        engine.typeSpace()
        #expect(proxy.text == "I don't know the ")
        engine.deleteBackward()
        #expect(proxy.text == "I don't know teh")
        // Undone words aren't corrected again.
        engine.typeSpace()
        #expect(proxy.text == "I don't know teh ")
    }

    @Test func noAutocorrectWhenFieldDisablesIt() {
        proxy.autocorrectionType = .no
        type("teh ")
        #expect(proxy.text == "Teh ")
    }

    @Test func leavesUrlsAndNamesAlone() {
        type("see example.cmo and Bao ")
        #expect(proxy.text.hasPrefix("See example.cmo and Bao"))
    }

    @Test func suggestionReplacesWordAndPunctuationTucksIn() throws {
        type("hel")
        let suggestion = try #require(engine.suggestions.first { $0.kind != .typed })
        engine.select(suggestion)
        #expect(proxy.text == "\(suggestion.text) ")
        engine.switchLayer(.numbers)
        engine.type(",")
        #expect(proxy.text == "\(suggestion.text), ")
    }

    @Test func typedSuggestionShowsAndKeepsWord() throws {
        type("teh")
        #expect(engine.suggestions.first?.kind == .typed)
        #expect(engine.suggestions.contains { $0.kind == .autocorrection && $0.text == "The" })
        let typed = try #require(engine.suggestions.first)
        engine.select(typed)
        #expect(proxy.text == "Teh ")
    }

    @Test func apostropheAndSpaceReturnToLetters() {
        engine.switchLayer(.numbers)
        engine.type("1")
        #expect(engine.layer == .numbers)
        engine.typeSpace()
        #expect(engine.layer == .letters)
        engine.switchLayer(.numbers)
        engine.type("'")
        #expect(engine.layer == .letters)
    }

    @Test func deleteWordRemovesWordAndSpaces() {
        proxy.autocorrectionType = .no
        engine.preferences.periodShortcut = false
        type("one two  ")
        engine.deleteWordBackward()
        #expect(proxy.text == "One ")
        type("end")
        engine.switchLayer(.numbers)
        engine.type(".")
        engine.deleteWordBackward()
        #expect(proxy.text == "One end")
    }

    @Test func predictionsFillTheBarBetweenWords() {
        var asked: [String] = []
        engine.onPredictionNeeded = { asked.append($0) }
        type("thank you for ")
        #expect(asked.last == "Thank you for ")
        #expect(engine.suggestions.isEmpty) // nothing until Hush answers
        engine.setPredictions(["your", "the", "this"], for: "Thank you for ")
        #expect(engine.suggestions.map(\.text) == ["your", "the", "this"])
        #expect(engine.suggestions.allSatisfy { $0.kind == .prediction })
        engine.select(engine.suggestions[0])
        #expect(proxy.text == "Thank you for your ")
    }

    @Test func predictionsAreCapitalizedAtSentenceStart() {
        type("done. ")
        engine.setPredictions(["the", "I"], for: "Done. ")
        #expect(engine.suggestions.map(\.text) == ["The", "I"])
    }

    @Test func stalePredictionsAreIgnored() {
        type("i am ")
        engine.setPredictions(["going"], for: "I was ")
        #expect(engine.suggestions.isEmpty)
    }

    @Test func completionsJoinTheTypedWord() {
        proxy.autocorrectionType = .no // keep the spell checker's guesses out of it
        engine.preferences.predictiveText = true
        type("sorry for the la")
        engine.setPredictions(["late", "last"], for: "Sorry for the la")
        // Predictions are off when the field turns off autocorrection, like iOS.
        #expect(!engine.suggestions.contains { $0.kind == .prediction })
        proxy.autocorrectionType = .default
        engine.refresh()
        engine.setPredictions(["late", "last"], for: "Sorry for the la")
        #expect(engine.suggestions.first == .init(text: "la", kind: .typed))
        #expect(engine.suggestions.contains(.init(text: "late", kind: .prediction)))
        #expect(engine.suggestions.count <= 3)
    }

    @Test func noPredictionsWhenTurnedOff() {
        var asked = false
        engine.onPredictionNeeded = { _ in asked = true }
        engine.preferences.predictiveText = false
        type("hello ")
        #expect(!asked)
    }

    @Test func sentenceStartDetection() {
        #expect(TypingEngine.isSentenceStart(""))
        #expect(TypingEngine.isSentenceStart("Hi. "))
        #expect(TypingEngine.isSentenceStart("Hi\n"))
        #expect(!TypingEngine.isSentenceStart("e.g."))
        #expect(!TypingEngine.isSentenceStart("Hi "))
    }
}

@MainActor
struct AutocorrectorTests {
    @Test func correctionsAreConservative() {
        let c = Autocorrector()
        for word in ["teh", "Teh"] where UITextChecker.hasLearnedWord(word) { UITextChecker.unlearnWord(word) }
        #expect(c.correction(for: "teh", atSentenceStart: false) == "the")
        #expect(c.correction(for: "Teh", atSentenceStart: true) == "The")
        #expect(c.correction(for: "im", atSentenceStart: false) == "I'm")
        #expect(c.correction(for: "i", atSentenceStart: false) == "I")
        #expect(c.correction(for: "hello", atSentenceStart: false) == nil)
        #expect(c.correction(for: "NASA", atSentenceStart: false) == nil)
        #expect(c.correction(for: "Bao", atSentenceStart: false) == nil)
    }

    @Test func lexiconReplacementsAndNames() {
        let c = Autocorrector()
        c.load([(userInput: "omw", documentText: "On my way!"), (userInput: "Ngyuen", documentText: "Ngyuen")])
        #expect(c.correction(for: "omw", atSentenceStart: false) == "On my way!")
        #expect(c.correction(for: "ngyuen", atSentenceStart: false) == nil)
    }

    @Test func editDistanceCountsSwapsOnce() {
        #expect(Autocorrector.editDistance("teh", "the") == 1)
        #expect(Autocorrector.editDistance("kitten", "sitting") == 3)
    }
}

@MainActor
struct KeyboardLayoutTests {
    @Test func rowsFillTheWidthWithoutOverlap() {
        for layer in [KeyboardLayer.letters, .numbers, .symbols] {
            for type in [UIKeyboardType.default, .emailAddress, .URL] {
                let rows = KeyboardLayout.rows(layer: layer, needsGlobe: true, keyboardType: type)
                let frames = KeyMetrics.portrait.frames(for: rows, width: 390)
                #expect(frames.count == 4)
                for row in frames {
                    for (a, b) in zip(row, row.dropFirst()) { #expect(a.maxX <= b.minX + 0.01) }
                    #expect(row.first!.minX >= 2.9)
                    #expect(row.last!.maxX <= 390 - 2.9)
                }
                // Rows with a flexible key or spread ends reach both edges.
                #expect(abs(frames[3].last!.maxX - 387) < 0.5)
            }
        }
    }
}
