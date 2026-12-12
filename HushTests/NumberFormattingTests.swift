import Foundation
import Testing
@testable import Hush

/// Parakeet's drafts (real ones from iPhone and Mac dictations, Dec 2026) and sentences the NeMo normalizer
/// gets wrong on its own, run through the real normalizer.
@Suite struct NumberFormattingTests {
    static let cases: [(String, String)] = [
        // iPhone drafts
        ("Let's meet at twelve thirty a.m. tomorrow.", "Let's meet at 12:30 a.m. tomorrow."),
        ("The call is at three fifteen p.m. on March third", "The call is at 3:15 p.m. on March 3"),
        ("I need twenty-five copies and it costs forty dollars.", "I need 25 copies and it costs $40."),
        ("Call me at five o'clock.", "Call me at 5 o'clock."),
        ("We sold one thousand two hundred units in twenty twenty-five.", "We sold 1200 units in 2025."),
        ("My flight leaves at seven forty-five in the morning.", "My flight leaves at 7:45 in the morning."),
        ("Today I walked about eight thousand steps.", "Today I walked about 8000 steps."),
        // Mac drafts
        ("Let's meet at twelve thirty aam tomorrow.", "Let's meet at 12:30 a.m. tomorrow."),
        ("The call is at 3:15 p.m. on March third.", "The call is at 3:15 p.m. on March 3."),
        ("I need twenty five copies and it cost forty dollars", "I need 25 copies and it cost $40"),
        ("We sold 1200 units in 2025.", "We sold 1200 units in 2025."),
        ("My flight leaves at 7:45 in the morning.", "My flight leaves at 7:45 in the morning."),
        // Parakeet's own digit styles
        ("Let's meet at 12.30am tomorrow.", "Let's meet at 12:30 a.m. tomorrow."),
        ("Let's meet at 12 30 a.m. tomorrow.", "Let's meet at 12:30 a.m. tomorrow."),
        ("Okay so let's meet at twelve thirty AM tomorrow, and I'll call you at five.", "Okay so let's meet at 12:30 a.m. tomorrow, and I'll call you at five."),
        ("Meet me at five pm.", "Meet me at 5 p.m."),
        // Must stay as words
        ("It's a once in a lifetime thing, period.", "It's a once in a lifetime thing, period."),
        ("Give me a second, I'll be there in five minutes.", "Give me a second, I'll be there in five minutes."),
        ("First things first, no one called.", "First things first, no one called."),
        ("One of the things I love is my two kids and one dog.", "One of the things I love is my two kids and one dog."),
        ("Put a comma here and a question mark there.", "Put a comma here and a question mark there."),
        ("I'll be there in a quarter of an hour, half past five.", "I'll be there in a quarter of an hour, half past five."),
        ("Ask Ellie if she still has the camping stove.", "Ask Ellie if she still has the camping stove."),
        ("There were twenty amazing people.", "There were 20 amazing people."),
        ("This is the second time, and I am fine.", "This is the second time, and I am fine."),
        ("Thanks a million.", "Thanks a million."),
        // Other numbers
        ("It's due on May twenty first.", "It's due on May 21."),
        ("About fifty percent of it.", "About 50 percent of it."),
        ("It costs five dollars and fifty cents.", "It costs $5.50."),
        ("We had a one-on-one this morning and it went well.", "We had a one-on-one this morning and it went well."),
        ("The store is open twenty-four seven.", "The store is open twenty-four seven."),
        ("I upgraded to the iPhone sixteen last week.", "I upgraded to the iPhone 16 last week."),
        ("Can you send me version two point oh of the deck?", "Can you send me version 2.0 of the deck?"),
        ("Two or three people said the same thing.", "Two or three people said the same thing."),
        ("She turned thirty last year, and we had a party for about forty people.", "She turned 30 last year, and we had a party for about 40 people."),
        ("The temperature dropped to minus five degrees.", "The temperature dropped to -5 degrees."),
        ("I'll take the nine fifteen train and get there around ten.", "I'll take the 9:15 train and get there around ten."),
        ("We need about two hundred and fifty grams of flour.", "We need about 250 grams of flour."),
        ("It's been a long day, I'm going to bed at eleven thirty.", "It's been a long day, I'm going to bed at 11:30."),
        ("Send it by June fifth, twenty twenty six.", "Send it by June 5, 2026."),
        ("We have a meeting at ten a.m. and another at two p.m.", "We have a meeting at 10 a.m. and another at 2 p.m."),
        ("The meeting is at ten fifteen a.m. Then lunch at noon.", "The meeting is at 10:15 a.m. Then lunch at noon."),
        ("It took forty five minutes, about two hours in total.", "It took 45 minutes, about two hours in total."),
        ("He ran twenty six miles.", "He ran 26 miles."),
        ("At one hundred dollars it's a steal.", "At $100 it's a steal."),
        ("I'll be there by six. Give me a second though.", "I'll be there by six. Give me a second though."),
        ("Hey, how are you doing today? Let's grab lunch.", "Hey, how are you doing today? Let's grab lunch."),
        // Not English
        ("Nous nous retrouvons à douze heures trente demain.", "Nous nous retrouvons à douze heures trente demain."),
    ]

    @Test func nemoEngineIsLinked() {
        #expect(NumberFormatting.isAvailable)
    }

    @Test(arguments: cases) func formats(_ input: String, _ expected: String) {
        #expect(NumberFormatting.format(input) == expected)
    }

    @Test func keepsSpacingBetweenSentences() {
        #expect(NumberFormatting.format("Call me at five o'clock.  Thanks!\nSee you.") == "Call me at 5 o'clock.  Thanks!\nSee you.")
    }

    @Test func keepsTextWhenTheNormalizerChangesOtherWords() {
        // A normalizer that rewrites a non-number word: the sentence is kept as Parakeet wrote it.
        let out = NumberFormatting.format("Meet me at the cafe. It costs forty dollars.") {
            $0.replacingOccurrences(of: "cafe", with: "café").replacingOccurrences(of: "forty dollars", with: "$40")
        }
        #expect(out == "Meet me at the cafe. It costs $40.")
    }
}
