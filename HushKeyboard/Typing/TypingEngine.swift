import UIKit

/// Typing behavior for the QWERTY keys: Shift and Caps Lock, layers, auto-capitalization, the "."
/// shortcut, autocorrection (undone by the next Delete), and the suggestion bar. Talks to the text field
/// only through `UITextDocumentProxy`.
@MainActor @Observable
final class TypingEngine {
    enum Shift: Equatable { case off, on, locked }

    struct Suggestion: Equatable, Identifiable {
        enum Kind: Equatable { case typed, autocorrection, candidate, prediction }
        var text: String
        var kind: Kind
        var id: String { "\(kind)|\(text)" }
    }

    private(set) var layer: KeyboardLayer = .letters {
        didSet { if layer != oldValue { onKeysChanged?() } }
    }
    private(set) var shift: Shift = .off {
        didSet { if shift != oldValue { onKeysChanged?() } }
    }
    private(set) var suggestions: [Suggestion] = []
    var needsGlobe = true {
        didSet { if needsGlobe != oldValue { onKeysChanged?() } }
    }
    var metrics = KeyMetrics.portrait
    var preferences = TypingPreferences()

    /// The keys need redrawing (layer, Shift, return key state).
    @ObservationIgnored var onKeysChanged: (() -> Void)?
    /// The text changed because of typing.
    @ObservationIgnored var onEdit: (() -> Void)?
    @ObservationIgnored let corrector = Autocorrector()
    @ObservationIgnored var now: () -> Date = { .now }

    @ObservationIgnored private let proxy: () -> (any UITextDocumentProxy)?
    @ObservationIgnored private var lastShiftTap: Date?
    @ObservationIgnored private var lastSpace: Date?
    /// The last autocorrection, so an immediate Delete restores what was typed.
    @ObservationIgnored private var lastCorrection: (original: String, replacement: String, boundary: String)?
    /// A trailing space added by a suggestion, so "." or "," can tuck in before it.
    @ObservationIgnored private var autoSpace = false
    /// Predictions from Hush and the text they were made for; shown only while that's still the text.
    @ObservationIgnored private var predicted: (text: String, words: [String])?
    @ObservationIgnored private var lastPredictionText: String?
    /// Asks for predictions for this text (the tail of the text before the cursor).
    @ObservationIgnored var onPredictionNeeded: ((String) -> Void)?

    static let wordEndingPunctuation: Set<String> = [".", ",", "?", "!", ";", ":"]

    init(proxy: @escaping () -> (any UITextDocumentProxy)?) {
        self.proxy = proxy
    }

    // MARK: - Field traits

    private var before: String { proxy()?.documentContextBeforeInput ?? "" }

    var keyboardType: UIKeyboardType { proxy()?.keyboardType ?? .default }
    var returnKeyType: UIReturnKeyType { proxy()?.returnKeyType ?? .default }

    var returnKeyEnabled: Bool {
        guard let proxy = proxy(), proxy.enablesReturnKeyAutomatically == true else { return true }
        return proxy.hasText
    }

    private var predictionsAllowed: Bool {
        guard preferences.predictiveText, let proxy = proxy() else { return false }
        if proxy.autocorrectionType == .no { return false }
        return ![.emailAddress, .URL, .twitter, .asciiCapableNumberPad, .numberPad, .phonePad, .decimalPad].contains(proxy.keyboardType ?? .default)
    }

    /// What predictions are keyed on: enough of the text before the cursor for the model's context.
    private var predictionText: String { String(before.suffix(1000)) }

    /// Predictions arrived for `text`.
    func setPredictions(_ words: [String], for text: String) {
        predicted = (text, words)
        updateSuggestions()
    }

    private var autocorrectAllowed: Bool {
        guard preferences.autoCorrection, let proxy = proxy() else { return false }
        if proxy.autocorrectionType == .no { return false }
        return ![.emailAddress, .URL, .twitter, .asciiCapableNumberPad, .numberPad, .phonePad, .decimalPad].contains(proxy.keyboardType ?? .default)
    }

    // MARK: - Keys

    /// A character key (letters arrive lowercase).
    func type(_ character: String) {
        guard let proxy = proxy() else { return }
        let text = layer == .letters && shift != .off ? character.uppercased() : character
        lastSpace = nil
        lastShiftTap = nil // a double-tap on Shift only counts with nothing typed in between
        if Self.wordEndingPunctuation.contains(text) {
            if autoSpace, before.hasSuffix(" ") {
                // "word |" + "," → "word, |"
                proxy.deleteBackward()
                proxy.insertText(text + " ")
                lastCorrection = nil
                finishEdit(keepAutoSpace: true)
                return
            }
            insertEndingWord(with: text)
        } else {
            proxy.insertText(text)
            lastCorrection = nil
        }
        if shift == .on { shift = .off }
        if layer != .letters, text == "'" { layer = .letters }
        finishEdit()
    }

    func typeSpace() {
        guard let proxy = proxy() else { return }
        let time = now()
        defer { lastSpace = time }
        // Double space after a word → ". "
        if preferences.periodShortcut, let last = lastSpace, time.timeIntervalSince(last) < 0.5,
           before.hasSuffix(" "), let previous = before.dropLast().last, previous.isLetter || previous.isNumber {
            proxy.deleteBackward()
            proxy.insertText(". ")
            lastCorrection = nil
            finishEdit()
            return
        }
        // A suggestion already added the space.
        if autoSpace, before.hasSuffix(" ") {
            finishEdit()
            return
        }
        insertEndingWord(with: " ")
        if layer != .letters { layer = .letters }
        finishEdit()
    }

    func typeReturn() {
        lastSpace = nil
        insertEndingWord(with: "\n")
        finishEdit()
    }

    func deleteBackward() {
        guard let proxy = proxy() else { return }
        lastSpace = nil
        if let correction = lastCorrection, before.hasSuffix(correction.replacement + correction.boundary) {
            for _ in 0..<(correction.replacement.count + correction.boundary.count) { proxy.deleteBackward() }
            proxy.insertText(correction.original)
            corrector.learn(correction.original)
            lastCorrection = nil
            finishEdit()
            return
        }
        lastCorrection = nil
        proxy.deleteBackward()
        finishEdit()
    }

    /// For a held Delete: removes trailing spaces plus the word (or run of punctuation) before them.
    func deleteWordBackward() {
        guard let proxy = proxy() else { return }
        var chars = Array(before)
        var count = 0
        func isWordCharacter(_ c: Character) -> Bool { c.isLetter || c.isNumber || c == "'" || c == "’" }
        while let last = chars.last, last.isWhitespace { chars.removeLast(); count += 1 }
        let deletingWord = chars.last.map(isWordCharacter) ?? false
        while let last = chars.last, !last.isWhitespace, isWordCharacter(last) == deletingWord {
            chars.removeLast(); count += 1
        }
        for _ in 0..<max(count, 1) { proxy.deleteBackward() }
        lastCorrection = nil
        lastSpace = nil
        finishEdit()
    }

    func tapShift() {
        let time = now()
        defer { lastShiftTap = time }
        if shift == .locked {
            shift = .off
        } else if let last = lastShiftTap, time.timeIntervalSince(last) < 0.35 {
            shift = .locked
        } else {
            shift = shift == .off ? .on : .off
        }
    }

    func switchLayer(_ newLayer: KeyboardLayer) {
        layer = newLayer
        if newLayer == .letters { updateAutoShift() }
    }

    /// Space-bar trackpad.
    func moveCursor(by offset: Int) {
        guard offset != 0 else { return }
        proxy()?.adjustTextPosition(byCharacterOffset: offset)
        lastCorrection = nil
        lastSpace = nil
        autoSpace = false
    }

    func select(_ suggestion: Suggestion) {
        guard let proxy = proxy() else { return }
        for _ in currentWord { proxy.deleteBackward() }
        proxy.insertText(suggestion.text + " ")
        if suggestion.kind == .typed { corrector.learn(suggestion.text) }
        lastCorrection = nil
        lastSpace = nil
        if shift == .on { shift = .off }
        finishEdit(keepAutoSpace: true)
    }

    /// The text changed from outside (cursor moved, a dictation was inserted, the field changed).
    func refresh() {
        updateAutoShift()
        updateSuggestions()
        onKeysChanged?()
    }

    /// Forget per-word state (e.g. after a dictation is inserted).
    func resetWordState() {
        lastCorrection = nil
        lastSpace = nil
        autoSpace = false
    }

    // MARK: - Words

    /// The word right before the cursor (letters and apostrophes).
    var currentWord: String {
        var word = ""
        for ch in before.reversed() {
            guard ch.isLetter || ch == "'" || ch == "’" else { break }
            word.insert(ch, at: word.startIndex)
        }
        while let first = word.first, first == "'" || first == "’" { word.removeFirst() }
        return word
    }

    /// Ends the current word with `boundary`, autocorrecting it first when appropriate.
    private func insertEndingWord(with boundary: String) {
        guard let proxy = proxy() else { return }
        lastCorrection = nil
        if let (word, replacement) = pendingCorrection() {
            for _ in word { proxy.deleteBackward() }
            proxy.insertText(replacement + boundary)
            lastCorrection = (word, replacement, boundary)
        } else {
            proxy.insertText(boundary)
        }
    }

    private func pendingCorrection() -> (String, String)? {
        guard autocorrectAllowed else { return nil }
        let word = currentWord
        guard !word.isEmpty else { return nil }
        let beforeWord = String(before.dropLast(word.count))
        // Skip URLs, emails, hashtags, "foo.bar": the word must start after a space or opening punctuation.
        if let ch = beforeWord.last, !(ch.isWhitespace || "([{\"“'‘".contains(ch)) { return nil }
        guard let replacement = corrector.correction(for: word, atSentenceStart: Self.isSentenceStart(beforeWord)),
              replacement != word else { return nil }
        return (word, replacement)
    }

    private func updateSuggestions() {
        var predictions: [String] = []
        if predictionsAllowed {
            let text = predictionText
            if text != lastPredictionText {
                lastPredictionText = text
                onPredictionNeeded?(text)
            }
            if let predicted, predicted.text == text { predictions = predicted.words }
        }
        let word = currentWord
        guard ![.emailAddress, .URL].contains(keyboardType) else { return setSuggestions([]) }
        guard !word.isEmpty else {
            // Between words: the next-word predictions, capitalized like the next letter would be.
            return setSuggestions(predictions.prefix(3).map { Suggestion(text: applyShift($0), kind: .prediction) })
        }
        var list = [Suggestion(text: word, kind: .typed)]
        if let (_, correction) = pendingCorrection() {
            list.append(Suggestion(text: correction, kind: .autocorrection))
        }
        // Completions that fit the sentence first, then the spell checker's guesses.
        let fill = predictions.map { Suggestion(text: $0, kind: .prediction) }
            + corrector.candidates(for: word, limit: 2).map { Suggestion(text: $0, kind: .candidate) }
        for suggestion in fill where list.count < 3 {
            if !list.contains(where: { $0.text.lowercased() == suggestion.text.lowercased() }) { list.append(suggestion) }
        }
        setSuggestions(list)
    }

    private func setSuggestions(_ list: [Suggestion]) {
        if list != suggestions { suggestions = list }
    }

    private func applyShift(_ word: String) -> String {
        switch shift {
        case .off: word
        case .on: word.prefix(1).uppercased() + word.dropFirst()
        case .locked: word.uppercased()
        }
    }

    // MARK: - Capitalization

    private func updateAutoShift() {
        guard shift != .locked else { return }
        let wanted: Shift = shouldCapitalize ? .on : .off
        if shift != wanted { shift = wanted }
    }

    private var shouldCapitalize: Bool {
        guard preferences.autoCapitalization, let proxy = proxy() else { return false }
        let text = before
        switch proxy.autocapitalizationType ?? .sentences {
        case .none: return false
        case .allCharacters: return true
        case .words: return text.last.map(\.isWhitespace) ?? true
        case .sentences: return (text.last.map(\.isWhitespace) ?? true) && Self.isSentenceStart(text)
        @unknown default: return false
        }
    }

    /// Whether text typed after `context` starts a sentence.
    static func isSentenceStart(_ context: String) -> Bool {
        let trailing = context.reversed().prefix { $0.isWhitespace }
        if trailing.contains(where: \.isNewline) { return true }
        let trimmed = context.dropLast(trailing.count)
        guard let last = trimmed.last else { return true }
        if ".!?…".contains(last) { return !trailing.isEmpty }
        return false
    }

    // MARK: -

    private func finishEdit(keepAutoSpace: Bool = false) {
        autoSpace = keepAutoSpace
        updateAutoShift()
        updateSuggestions()
        onKeysChanged?()
        onEdit?()
    }
}
