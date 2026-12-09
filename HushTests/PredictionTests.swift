import Foundation
import Testing
@testable import Hush

@Suite struct PredictionQueryTests {
    @Test func nextWordAfterSpace() throws {
        let query = try #require(PredictionQuery.parse("Thank you so much for "))
        #expect(query == PredictionQuery(context: "Thank you so much for", prefix: "", spaceBefore: true))
    }

    @Test func completesThePartialWord() throws {
        let query = try #require(PredictionQuery.parse("Sorry for the la"))
        #expect(query == PredictionQuery(context: "Sorry for the", prefix: "la", spaceBefore: true))
        #expect(PredictionQuery.parse("I don't")?.prefix == "don't")
    }

    @Test func startOfLineHasNoLeadingSpace() throws {
        #expect(PredictionQuery.parse("") == PredictionQuery(context: "", prefix: "", spaceBefore: false))
        #expect(PredictionQuery.parse("Hi,\n")?.spaceBefore == false)
        #expect(PredictionQuery.parse("He said \"we")?.spaceBefore == false)
    }

    @Test func nothingMidToken() {
        #expect(PredictionQuery.parse("Hello,") == nil) // no space yet
        #expect(PredictionQuery.parse("example.co") == nil) // inside a URL
        #expect(PredictionQuery.parse("abc123") == nil)
    }

    @Test func longContextStartsAtAWordBoundary() throws {
        let text = String(repeating: "lorem ipsum ", count: 100) + "and "
        let query = try #require(PredictionQuery.parse(text))
        #expect(query.context.count <= PredictionQuery.maxContextCharacters)
        #expect(query.context.hasPrefix("lorem") || query.context.hasPrefix("ipsum"))
        #expect(query.context.hasSuffix("and"))
    }
}

@Suite struct PredictionBridgeTests {
    @Test func requestAndResultRoundTrip() {
        let defaults = UserDefaults(suiteName: "hush-tests-\(UUID().uuidString)")!
        #expect(KeyboardBridge.readPredictionRequest(from: defaults) == nil)
        KeyboardBridge.writePredictionRequest(.init(id: 7, text: "I'm running a bit "), to: defaults)
        #expect(KeyboardBridge.readPredictionRequest(from: defaults) == .init(id: 7, text: "I'm running a bit "))
        let result = KeyboardBridge.PredictionResult(id: 7, text: "I'm running a bit ", words: ["late", "of", "behind"])
        KeyboardBridge.writePredictionResult(result, to: defaults)
        #expect(KeyboardBridge.readPredictionResult(from: defaults) == result)
    }

    @Test func predictiveTextIsOnByDefaultAndStored() {
        let defaults = UserDefaults(suiteName: "hush-tests-\(UUID().uuidString)")!
        #expect(KeyboardBridge.readTypingPreferences(from: defaults).predictiveText)
        // (The tests compile their own TypingPreferences for the typing engine; use the app's here.)
        var prefs = KeyboardBridge.readTypingPreferences(from: defaults)
        prefs.predictiveText = false
        KeyboardBridge.writeTypingPreferences(prefs, to: defaults)
        #expect(!KeyboardBridge.readTypingPreferences(from: defaults).predictiveText)
    }
}
