import UIKit

/// The three key layers of an English iPhone keyboard.
enum KeyboardLayer: Equatable, Sendable { case letters, numbers, symbols }

/// What a key does. Letters are stored lowercase; the keys view applies Shift when drawing and typing.
enum KeyKind: Equatable, Sendable {
    case character(String)
    case shift
    case delete
    case layer(KeyboardLayer)
    case globe
    case space
    case returnKey
}

struct KeyDef: Equatable, Sendable {
    var kind: KeyKind
    /// Width in letter-key units (a 10-key row is 10 units). Ignored for flexible keys.
    var width: CGFloat = 1
    /// Takes whatever width is left in the row (the space bar).
    var flexible = false

    static func char(_ s: String) -> KeyDef { KeyDef(kind: .character(s)) }

    var isCharacter: Bool { if case .character = kind { true } else { false } }
}

/// One row: keys plus how leftover width is used.
struct KeyRow: Equatable, Sendable {
    enum Fill: Equatable, Sendable {
        /// Center the keys (e.g. the 9-key "asdf…" row).
        case center
        /// Put leftover width in the gaps after the first key and before the last (Shift … Delete rows).
        case spreadEnds
        /// A flexible key takes the leftover.
        case flexible
    }
    var keys: [KeyDef]
    var fill: Fill
}

enum KeyboardLayout {
    static func rows(layer: KeyboardLayer, needsGlobe: Bool, keyboardType: UIKeyboardType) -> [KeyRow] {
        var rows: [KeyRow]
        switch layer {
        case .letters:
            rows = [
                KeyRow(keys: "qwertyuiop".map { .char(String($0)) }, fill: .center),
                KeyRow(keys: "asdfghjkl".map { .char(String($0)) }, fill: .center),
                KeyRow(keys: [KeyDef(kind: .shift, width: 1.35)] + "zxcvbnm".map { .char(String($0)) } + [KeyDef(kind: .delete, width: 1.35)], fill: .spreadEnds),
            ]
        case .numbers:
            rows = [
                KeyRow(keys: "1234567890".map { .char(String($0)) }, fill: .center),
                KeyRow(keys: ["-", "/", ":", ";", "(", ")", "$", "&", "@", "\""].map { .char($0) }, fill: .center),
                KeyRow(keys: [KeyDef(kind: .layer(.symbols), width: 1.35)] + punctuationRow + [KeyDef(kind: .delete, width: 1.35)], fill: .spreadEnds),
            ]
        case .symbols:
            rows = [
                KeyRow(keys: ["[", "]", "{", "}", "#", "%", "^", "*", "+", "="].map { .char($0) }, fill: .center),
                KeyRow(keys: ["_", "\\", "|", "~", "<", ">", "€", "£", "¥", "•"].map { .char($0) }, fill: .center),
                KeyRow(keys: [KeyDef(kind: .layer(.numbers), width: 1.35)] + punctuationRow + [KeyDef(kind: .delete, width: 1.35)], fill: .spreadEnds),
            ]
        }
        rows.append(bottomRow(layer: layer, needsGlobe: needsGlobe, keyboardType: keyboardType))
        return rows
    }

    private static var punctuationRow: [KeyDef] {
        [".", ",", "?", "!", "'"].map { KeyDef(kind: .character($0), width: 1.4) }
    }

    private static func bottomRow(layer: KeyboardLayer, needsGlobe: Bool, keyboardType: UIKeyboardType) -> KeyRow {
        var keys = [KeyDef(kind: .layer(layer == .letters ? .numbers : .letters), width: 1.3)]
        if needsGlobe { keys.append(KeyDef(kind: .globe, width: 1.3)) }
        // Field-specific keys next to the space bar, like the system keyboard.
        switch keyboardType {
        case .emailAddress:
            keys += [KeyDef(kind: .space, flexible: true), .char("@"), .char(".")]
        case .URL:
            keys += [.char("/"), KeyDef(kind: .space, flexible: true), .char(".")]
        case .twitter:
            keys += [KeyDef(kind: .space, flexible: true), .char("@"), .char("#")]
        case .webSearch:
            keys += [KeyDef(kind: .space, flexible: true), .char(".")]
        default:
            keys.append(KeyDef(kind: .space, flexible: true))
        }
        keys.append(KeyDef(kind: .returnKey, width: 2.3))
        return KeyRow(keys: keys, fill: .flexible)
    }

    /// Long-press alternates (accents, typographic punctuation, currencies).
    static func alternates(for character: String) -> [String] {
        switch character {
        case "a": ["à", "á", "â", "ä", "æ", "ã", "å", "ā"]
        case "e": ["è", "é", "ê", "ë", "ē", "ė", "ę"]
        case "i": ["î", "ï", "í", "ī", "į", "ì"]
        case "o": ["ô", "ö", "ò", "ó", "œ", "ø", "ō", "õ"]
        case "u": ["û", "ü", "ù", "ú", "ū"]
        case "y": ["ÿ"]
        case "c": ["ç", "ć", "č"]
        case "n": ["ñ", "ń"]
        case "s": ["ß", "ś", "š"]
        case "z": ["ž", "ź", "ż"]
        case "l": ["ł"]
        case "-": ["–", "—", "•"]
        case "/": ["\\"]
        case "$": ["€", "£", "¥", "₩", "₹", "¢"]
        case "&": ["§"]
        case "\"": ["“", "”", "„", "«", "»"]
        case "'": ["’", "‘", "`"]
        case ".": ["…"]
        case "?": ["¿"]
        case "!": ["¡"]
        case "%": ["‰"]
        case "0": ["°"]
        default: []
        }
    }
}

/// Key geometry for one keyboard size.
struct KeyMetrics: Equatable, Sendable {
    var keyHeight: CGFloat
    var rowGap: CGFloat
    var keyGap: CGFloat = 6
    var sideInset: CGFloat = 3
    var topInset: CGFloat = 8
    var bottomInset: CGFloat = 4

    static let portrait = KeyMetrics(keyHeight: 43, rowGap: 11)
    static let landscape = KeyMetrics(keyHeight: 32, rowGap: 6, topInset: 5, bottomInset: 3)

    func height(rows: Int) -> CGFloat {
        topInset + CGFloat(rows) * keyHeight + CGFloat(max(rows - 1, 0)) * rowGap + bottomInset
    }

    /// Frames for every key, row by row, for a keyboard `width` points wide.
    func frames(for rows: [KeyRow], width: CGFloat) -> [[CGRect]] {
        let available = width - 2 * sideInset
        let unit = (available - 9 * keyGap) / 10
        func fixedWidth(_ key: KeyDef) -> CGFloat { key.width * unit + (key.width - 1) * keyGap }

        return rows.enumerated().map { index, row in
            let y = topInset + CGFloat(index) * (keyHeight + rowGap)
            let gaps = CGFloat(max(row.keys.count - 1, 0)) * keyGap
            let fixed = row.keys.filter { !$0.flexible }.reduce(0) { $0 + fixedWidth($1) }
            let leftover = max(available - gaps - fixed, 0)
            let flexibleCount = CGFloat(row.keys.filter(\.flexible).count)

            var x = sideInset
            if row.fill == .center { x += leftover / 2 }
            var frames: [CGRect] = []
            for (i, key) in row.keys.enumerated() {
                let w = key.flexible ? leftover / max(flexibleCount, 1) : fixedWidth(key)
                frames.append(CGRect(x: x, y: y, width: w, height: keyHeight))
                x += w + keyGap
                if row.fill == .spreadEnds, i == 0 || i == row.keys.count - 2 { x += leftover / 2 }
            }
            return frames
        }
    }
}
