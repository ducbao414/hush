import FluidAudio
import Foundation
import NaturalLanguage

/// Writes spoken numbers, times and money as digits ("twelve thirty a.m." → "12:30 a.m.", "forty dollars" → "$40")
/// in Parakeet's English output, which spells them out or not depending on the recording.
///
/// The conversion itself is NeMo's inverse text normalization (FluidAudio's `TextNormalizer`, in the mode
/// that keeps everyday small numbers like "one of the" as words). Around it:
/// - clock times are written here first ("ten a.m.", "at eleven thirty"), which NeMo handles unevenly;
/// - words it would wrongly turn into symbols, abbreviations or ordinals ("period", "comma", "grams",
///   "first things first", "give me a second") are hidden from it;
/// - times are made consistent ("1230 a.m.", "12.30am", "07:45" → "12:30 a.m.", "7:45");
/// - a final check keeps a sentence as Parakeet wrote it if anything other than numbers changed.
/// Style: "12:30 a.m." (Parakeet's), and "8000" / "1200" without separators (NeMo's).
enum NumberFormatting {
    /// False only if FluidAudio was built without its NeMo engine (then `format` changes nothing but times).
    static var isAvailable: Bool { TextNormalizer.shared.isNativeAvailable }

    static func format(_ text: String) -> String {
        format(text) { TextNormalizer.shared.normalizeSentence($0, maxSpanTokens: 0, smallNumbersAsWords: true) }
    }

    /// `normalize` is the NeMo sentence normalizer; injected so tests can run without it.
    static func format(_ text: String, normalize: (String) -> String) -> String {
        guard !text.isEmpty, isEnglish(text) else { return text }
        // Sentence by sentence, so one sentence that fails the check doesn't undo the others.
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = text
        var out = ""
        var cursor = text.startIndex
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            out += text[cursor..<range.lowerBound]
            out += formatSentence(String(text[range]), normalize: normalize)
            cursor = range.upperBound
            return true
        }
        out += text[cursor...]
        return out
    }

    static func formatSentence(_ sentence: String, normalize: (String) -> String) -> String {
        // NeMo trims; keep the sentence's own surrounding spaces.
        let trimmed = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let core = sentence.range(of: trimmed), !trimmed.isEmpty else { return sentence }
        let lead = sentence[..<core.lowerBound], trail = sentence[core.upperBound...]

        var working = joinHyphenatedNumbers(trimmed)
        working = writeTimes(spellOClock(working))
        let (masked, restore) = mask(working)
        var result = tidyTimes(expandThousands(restoreMasks(normalize(masked), restore)))
        result = rehyphenate(result, like: trimmed)
        guard onlyNumbersChanged(from: trimmed, to: result) else { return lead + tidyTimes(trimmed) + trail }
        return lead + result + trail
    }

    /// Puts back hyphens in number words that stayed words ("twenty-four seven").
    static func rehyphenate(_ text: String, like original: String) -> String {
        let word = (units + teens + tens + ordinals).joined(separator: "|")
        guard let re = try? NSRegularExpression(pattern: "(?i)\\b(?:\(word))(?:-(?:\(word)))+\\b") else { return text }
        var out = text
        for m in re.matches(in: original, range: NSRange(original.startIndex..., in: original)) {
            guard let r = Range(m.range, in: original) else { continue }
            let hyphenated = String(original[r])
            out = out.replacingOccurrences(of: hyphenated.replacingOccurrences(of: "-", with: " "), with: hyphenated)
        }
        return out
    }

    // MARK: - Before

    static let units = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine"]
    static let teens = ["ten", "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen"]
    static let tens = ["twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety"]
    static let scales = ["hundred", "thousand", "million", "billion", "trillion"]
    static let ordinals = [
        "first", "second", "third", "fourth", "fifth", "sixth", "seventh", "eighth", "ninth", "tenth",
        "eleventh", "twelfth", "thirteenth", "fourteenth", "fifteenth", "sixteenth", "seventeenth", "eighteenth",
        "nineteenth", "twentieth", "thirtieth",
    ]
    static let months = [
        "january", "february", "march", "april", "may", "june", "july", "august", "september", "october",
        "november", "december",
    ]
    static var numberWords: Set<String> { Set(units + teens + tens + scales) }

    /// Parakeet hyphenates ("twenty-five", "seven-forty-five", "twenty-twenty-five"); NeMo wants spaces.
    static func joinHyphenatedNumbers(_ text: String) -> String {
        let word = (units + teens + tens + ordinals).joined(separator: "|")
        return text.replacingOccurrences(
            of: "(?i)\\b(\(word))-(?=(\(word))\\b)", with: "$1 ", options: .regularExpression
        ).replacingOccurrences(
            of: "(?i)\\b(\(word))-(?=(\(word))\\b)", with: "$1 ", options: .regularExpression
        )
    }

    /// "five o'clock" → "5 o'clock" (NeMo would write "05:00").
    static func spellOClock(_ text: String) -> String {
        var out = text
        let hours = ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve"]
        for (i, h) in hours.enumerated() {
            out = out.replacingOccurrences(
                of: "(?i)\\b\(h)(\\s+o['’]clock)\\b", with: "\(i + 1)$1", options: .regularExpression)
        }
        return out
    }

    static let hourWords = ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve"]

    /// Clock times NeMo handles unevenly ("ten a.m." stays words, "eleven thirty" becomes "1130"): written here
    /// when a.m./p.m. follows, or a word like "at" or "until" comes before an hour and minutes.
    static func writeTimes(_ text: String) -> String {
        let digit = units.dropFirst().joined(separator: "|")
        let hour = "(" + hourWords.joined(separator: "|") + ")"
        let minute = "(oh\\s+(?:\(digit))|(?:\(teens.joined(separator: "|")))|(?:twenty|thirty|forty|fifty)(?:\\s+(?:\(digit)))?)"
        let ampm = "(a\\.?\\s?m\\.?|p\\.?\\s?m\\.?|aam|pam)(?![a-z])"
        let prep = "(at|by|around|until|till|til|before|after|from|since|past)"
        let notAfterNumber = "(?<!(?:twenty|thirty|forty|fifty|sixty|seventy|eighty|ninety|hundred|thousand|oh|point)\\s)"
        let notBeforeAmount = "(?!\\s+(?:hundred|thousand|million|billion|dollars?|cents?|percent|pounds?|euros?))"
        let pattern = "(?i)\\b(?:\(prep)\\s+)?\(notAfterNumber)\\b\(hour)(?:\\s+\(minute))?\(notBeforeAmount)(?:\\s+\(ampm))?"
        guard let re = try? NSRegularExpression(pattern: pattern) else { return text }
        var out = text
        for m in re.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            func group(_ i: Int) -> String? { Range(m.range(at: i), in: text).map { String(text[$0]) } }
            let prepText = group(1), minuteText = group(3), ampmText = group(4)
            guard ampmText != nil || (prepText != nil && minuteText != nil),
                  let hourText = group(2), let h = hourWords.firstIndex(of: hourText.lowercased()),
                  let whole = Range(m.range, in: out) else { continue }
            var time = String(h + 1)
            if let minuteText { time += String(format: ":%02d", minuteValue(minuteText)) }
            if let ampmText { time += " " + (ampmText.lowercased().hasPrefix("p") ? "p.m." : "a.m.") }
            out.replaceSubrange(whole, with: (prepText.map { $0 + " " } ?? "") + time)
        }
        return out
    }

    private static func minuteValue(_ words: String) -> Int {
        let parts = words.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        var value = 0
        for p in parts {
            if let i = units.firstIndex(of: p) { value += i }
            else if let i = teens.firstIndex(of: p) { value += 10 + i }
            else if let i = tens.firstIndex(of: p) { value += 20 + 10 * i }
        }
        return value
    }

    /// Words NeMo would turn into punctuation, symbols, abbreviations or ordinals where people mean the word.
    static let protectedPhrases = [
        "question mark", "exclamation point", "exclamation mark", "period", "comma", "colon", "semicolon",
        "slash", "plus", "dash", "hyphen", "dot", "hash", "quarter", "half", "a million", "a billion", "a trillion",
        "twenty four seven",
        // Units stay spelled out ("250 grams", not "250 g").
        "grams?", "kilograms?", "kilos?", "pounds?", "ounces?", "miles?", "kilometers?", "kilometres?", "meters?",
        "metres?", "centimeters?", "centimetres?", "millimeters?", "millimetres?", "feet", "foot", "inch(?:es)?",
        "liters?", "litres?", "milliliters?", "millilitres?", "gallons?", "degrees?", "minutes?", "hours?",
        "seconds", "days?", "weeks?", "months?", "years?", "mph", "kph", "percent",
    ]

    private static func sentinel(_ i: Int) -> String { String(UnicodeScalar(0xE000 + UInt32(i))!) }

    /// Replaces protected words with private-use characters NeMo leaves alone. Ordinals are protected
    /// unless they follow a month ("March third" → "March 3"; "first things first" stays).
    static func mask(_ text: String) -> (String, [String: String]) {
        var out = text
        var restore: [String: String] = [:]
        var i = 0
        func hide(_ pattern: String) {
            guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return }
            while let m = re.firstMatch(in: out, range: NSRange(out.startIndex..., in: out)),
                  let r = Range(m.range(at: m.numberOfRanges > 1 && m.range(at: 1).location != NSNotFound ? 1 : 0), in: out) {
                let key = sentinel(i); i += 1
                restore[key] = String(out[r])
                out.replaceSubrange(r, with: key)
            }
        }
        for phrase in protectedPhrases {
            hide("\\b" + phrase.replacingOccurrences(of: " ", with: "\\s+") + "\\b")
        }
        let month = months.joined(separator: "|")
        let ordinal = ordinals.joined(separator: "|")
        // An ordinal not right after a month (and not part of "twenty first" after a month).
        hide("(?<!\\b(?:\(month))\\s)(?<!\\b(?:\(month))\\s(?:twenty|thirty)\\s)\\b(\(ordinal))\\b")
        return (out, restore)
    }

    static func restoreMasks(_ text: String, _ restore: [String: String]) -> String {
        restore.reduce(text) { $0.replacingOccurrences(of: $1.key, with: $1.value) }
    }

    // MARK: - After

    /// NeMo writes "8 thousand" in this mode; "8000" matches how it writes 1200.
    static func expandThousands(_ text: String) -> String {
        guard let re = try? NSRegularExpression(pattern: "\\b([1-9][0-9]{0,2}) thousand\\b") else { return text }
        var out = text
        for m in re.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            guard let whole = Range(m.range, in: out), let digits = Range(m.range(at: 1), in: out),
                  let n = Int(out[digits]) else { continue }
            out.replaceSubrange(whole, with: String(n * 1000))
        }
        return out
    }

    /// One time style: "12:30 a.m.", "7:45", "5 p.m."
    static func tidyTimes(_ text: String) -> String {
        var out = text
        let ampm = "(?:([ap])\\.?\\s?m\\.?|([ap])am)(?![a-z])"
        // "1230 a.m.", "12.30am", "12 30 a.m.", "12:30 AM" → "12:30 a.m."
        out = out.replacingOccurrences(
            of: "(?i)\\b0?(1[0-2]|[1-9])[ .:]?([0-5][0-9])\\s*" + ampm,
            with: "$1:$2 $3$4.m.", options: .regularExpression)
        // "5:00 p.m." → "5 p.m."; "5pm", "5 PM" → "5 p.m."
        out = out.replacingOccurrences(
            of: "(?i)\\b0?(1[0-2]|[1-9])(?::00)?\\s*" + ampm,
            with: "$1 $2$3.m.", options: .regularExpression)
        out = out.replacingOccurrences(of: "(?i)\\b([ap])\\.m\\.", with: "$1.m.", options: .regularExpression)
        out = lowercaseMeridiem(out)
        // "07:45" → "7:45"
        out = out.replacingOccurrences(of: "\\b0([1-9]:[0-5][0-9])\\b", with: "$1", options: .regularExpression)
        // "a.m.." at the end of a sentence.
        out = out.replacingOccurrences(of: "([ap])\\.m\\.\\.", with: "$1.m.", options: .regularExpression)
        return out
    }

    private static func lowercaseMeridiem(_ text: String) -> String {
        text.replacingOccurrences(of: "A.m.", with: "a.m.").replacingOccurrences(of: "P.m.", with: "p.m.")
    }

    // MARK: - Checks

    /// Parakeet also transcribes other European languages; NeMo here is English-only.
    static func isEnglish(_ text: String) -> Bool {
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = [.english, .french, .german, .spanish, .italian, .portuguese, .dutch, .polish, .russian, .ukrainian, .swedish, .danish, .finnish, .czech, .romanian, .hungarian, .greek]
        recognizer.processString(text)
        guard let top = recognizer.dominantLanguage else { return true }
        if top == .english { return true }
        let english = recognizer.languageHypotheses(withMaximum: 5)[.english] ?? 0
        return english > 0.3
    }

    /// Words that may disappear when a number is written as digits.
    static var numericWords: Set<String> {
        numberWords.union(ordinals).union([
            "and", "a", "oh", "o", "point", "dollar", "dollars", "cent", "cents", "percent", "am", "pm", "m",
            "minus", "negative", "th", "st", "nd", "rd", "aam", "pam", "p",
        ])
    }

    /// True if only number-related words changed (compared case-insensitively, as word counts).
    static func onlyNumbersChanged(from original: String, to formatted: String) -> Bool {
        func words(_ s: String) -> [String: Int] {
            var counts: [String: Int] = [:]
            let re = try! NSRegularExpression(pattern: "[A-Za-z]+(?:['’][A-Za-z]+)?")
            for m in re.matches(in: s, range: NSRange(s.startIndex..., in: s)) {
                counts[String(s[Range(m.range, in: s)!]).lowercased(), default: 0] += 1
            }
            return counts
        }
        let before = words(original), after = words(formatted)
        let allowed = numericWords
        for (w, n) in before where (after[w] ?? 0) < n && !allowed.contains(w) { return false }
        for (w, n) in after where (before[w] ?? 0) < n && !allowed.contains(w) { return false }
        return true
    }
}
