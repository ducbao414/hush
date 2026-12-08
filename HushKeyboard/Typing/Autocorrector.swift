import UIKit

/// English spelling help for the keyboard: suggestions while typing, and conservative
/// autocorrection when a word ends. Built on `UITextChecker` plus the user's text replacements.
@MainActor
final class Autocorrector {
    private let checker = UITextChecker()
    private let language: String
    /// Words never to correct (lowercased): learned this session, or from the user's lexicon (contacts…).
    private var known: Set<String> = []
    /// Text replacements from Settings › General › Keyboard (lowercased shortcut → phrase).
    private var replacements: [String: String] = [:]
    /// Also teach learned words to the system spell checker, so they stick across sessions (off in tests).
    var persistsLearnedWords = true

    init(language: String = "en_US") {
        self.language = language
    }

    /// Feeds in the user's supplementary lexicon (text replacements, contact names).
    func load(_ entries: [(userInput: String, documentText: String)]) {
        for entry in entries {
            let input = entry.userInput.lowercased()
            if entry.userInput == entry.documentText || input == entry.documentText.lowercased() {
                known.insert(input) // a name or plain word: just don't "correct" it
            } else {
                replacements[input] = entry.documentText
            }
            for word in entry.documentText.split(whereSeparator: { !$0.isLetter && $0 != "'" }) {
                known.insert(word.lowercased())
            }
        }
    }

    /// Stop correcting `word` (the user undid a correction or picked it as typed).
    func learn(_ word: String) {
        known.insert(word.lowercased())
        if persistsLearnedWords, !UITextChecker.hasLearnedWord(word) { UITextChecker.learnWord(word) }
    }

    /// The replacement to apply when `word` is finished, or nil to leave it.
    func correction(for word: String, atSentenceStart: Bool) -> String? {
        let lower = word.lowercased()
        if let phrase = replacements[lower] { return phrase }
        guard !known.contains(lower) else { return nil }
        if lower == "i" { return "I" }
        if let contraction = Self.contractions[lower] { return Self.matchCase(contraction, to: word) }

        guard word.count >= 2, word.allSatisfy({ $0.isLetter || $0 == "'" }) else { return nil }
        if word.count > 1, word == word.uppercased() { return nil } // an acronym
        // A capitalized word mid-sentence is probably a name.
        if word.first?.isUppercase == true, !atSentenceStart { return nil }
        guard isMisspelled(word) else { return nil }

        let maxDistance = word.count <= 3 ? 1 : 2
        let guess = guesses(for: word).first { guess in
            !guess.contains(" ") && !guess.contains("-")
                && Self.editDistance(lower, guess.lowercased()) <= maxDistance
        }
        return guess.map { Self.matchCase($0, to: word) }
    }

    /// Up to `limit` words for the suggestion bar: corrections if misspelled, otherwise completions.
    func candidates(for word: String, limit: Int = 2) -> [String] {
        guard !word.isEmpty else { return [] }
        let lower = word.lowercased()
        var results: [String] = []
        if let phrase = replacements[lower] { results.append(phrase) }
        if let contraction = Self.contractions[lower] { results.append(Self.matchCase(contraction, to: word)) }
        if word.count >= 2, !known.contains(lower), isMisspelled(word) {
            results += guesses(for: word).filter { !$0.contains(" ") }.map { Self.matchCase($0, to: word) }
        }
        let range = NSRange(location: 0, length: (word as NSString).length)
        let completions = checker.completions(forPartialWordRange: range, in: word, language: language) ?? []
        results += completions.map { Self.matchCase($0, to: word) }

        var seen: Set<String> = [lower]
        return results.filter { seen.insert($0.lowercased()).inserted }.prefix(limit).map { $0 }
    }

    func isMisspelled(_ word: String) -> Bool {
        let range = NSRange(location: 0, length: (word as NSString).length)
        let found = checker.rangeOfMisspelledWord(in: word, range: range, startingAt: 0, wrap: false, language: language)
        return found.location != NSNotFound
    }

    private func guesses(for word: String) -> [String] {
        let range = NSRange(location: 0, length: (word as NSString).length)
        return checker.guesses(forWordRange: range, in: word, language: language) ?? []
    }

    // MARK: - Helpers

    /// Common apostrophe-less contractions. Ambiguous ones ("its", "lets", "well", "ill", "id") are left out.
    static let contractions: [String: String] = [
        "im": "I'm", "ive": "I've", "dont": "don't", "cant": "can't", "wont": "won't",
        "didnt": "didn't", "doesnt": "doesn't", "isnt": "isn't", "wasnt": "wasn't",
        "arent": "aren't", "werent": "weren't", "couldnt": "couldn't", "shouldnt": "shouldn't",
        "wouldnt": "wouldn't", "hasnt": "hasn't", "havent": "haven't", "hadnt": "hadn't",
        "thats": "that's", "whats": "what's", "theres": "there's", "youre": "you're",
        "theyre": "they're", "weve": "we've", "youve": "you've", "theyve": "they've",
        "youll": "you'll", "theyll": "they'll", "shes": "she's", "hes": "he's",
        "wouldve": "would've", "couldve": "could've", "shouldve": "should've", "aint": "ain't",
    ]

    /// Copies the capitalization of the typed word's first letter (keeps "I" capitalized).
    static func matchCase(_ replacement: String, to typed: String) -> String {
        guard let first = typed.first, first.isUppercase, let r = replacement.first else { return replacement }
        return r.uppercased() + replacement.dropFirst()
    }

    /// Optimal string alignment distance (Levenshtein plus adjacent swaps).
    static func editDistance(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        guard !a.isEmpty else { return b.count }
        guard !b.isEmpty else { return a.count }
        var d = Array(repeating: Array(repeating: 0, count: b.count + 1), count: a.count + 1)
        for i in 0...a.count { d[i][0] = i }
        for j in 0...b.count { d[0][j] = j }
        for i in 1...a.count {
            for j in 1...b.count {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                d[i][j] = min(d[i - 1][j] + 1, d[i][j - 1] + 1, d[i - 1][j - 1] + cost)
                if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] {
                    d[i][j] = min(d[i][j], d[i - 2][j - 2] + 1)
                }
            }
        }
        return d[a.count][b.count]
    }
}
