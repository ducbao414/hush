import UIKit

/// The QWERTY keys. Drawn and hit-tested by hand (not one button per key) so typing feels like the
/// system keyboard: no dead zones between keys, fast multi-touch rollover, key previews, long-press
/// accents, a space-bar trackpad, and a repeating Delete.
@MainActor
final class KeysView: UIView, UIInputViewAudioFeedback {
    let engine: TypingEngine
    weak var controller: UIInputViewController?
    /// A view covering the whole keyboard, above everything else, for key previews: the top row's
    /// previews rise over the suggestion bar.
    weak var overlay: UIView? {
        didSet {
            preview.removeFromSuperview()
            overlay?.addSubview(preview)
        }
    }

    private var rows: [KeyRow] = []
    private var caps: [[KeyCapView]] = []
    private var touchStates: [ObjectIdentifier: TouchState] = [:]
    private let preview = KeyPreviewView()
    private let haptics = UIImpactFeedbackGenerator(style: .light)

    var enableInputClicksWhenVisible: Bool { true }

    init(engine: TypingEngine) {
        self.engine = engine
        super.init(frame: .zero)
        isMultipleTouchEnabled = true
        isExclusiveTouch = false
        backgroundColor = .clear
        reload()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    // MARK: - Layout

    /// Rebuilds the keys if the layout changed (layer, globe, field type), then refreshes their labels.
    func reload() {
        let newRows = KeyboardLayout.rows(layer: engine.layer, needsGlobe: engine.needsGlobe, keyboardType: engine.keyboardType)
        if newRows != rows {
            rows = newRows
            caps.joined().forEach { $0.removeFromSuperview() }
            caps = rows.map { row in
                row.keys.map { def in
                    let cap = KeyCapView(def: def)
                    cap.onAccessibilityActivate = { [weak self] in self?.perform(def.kind) }
                    addSubview(cap)
                    return cap
                }
            }
            // Touches that started on the old keys keep going, but no longer point at a key.
            for state in touchStates.values { state.key = nil }
            setNeedsLayout()
        }
        let returnTitle = Self.title(for: engine.returnKeyType)
        let returnIsPrimary = ![.default, .next, .continue].contains(engine.returnKeyType)
        let returnEnabled = engine.returnKeyEnabled
        for cap in caps.joined() {
            cap.update(shift: engine.shift, returnTitle: returnTitle, returnIsPrimary: returnIsPrimary, returnEnabled: returnEnabled)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let frames = engine.metrics.frames(for: rows, width: bounds.width)
        for (r, row) in caps.enumerated() {
            for (i, cap) in row.enumerated() where r < frames.count && i < frames[r].count {
                cap.frame = frames[r][i]
            }
        }
    }

    private struct KeyRef: Equatable { var row: Int; var index: Int }

    private func cap(_ ref: KeyRef?) -> KeyCapView? {
        guard let ref, ref.row < caps.count, ref.index < caps[ref.row].count else { return nil }
        return caps[ref.row][ref.index]
    }

    /// The key nearest to `point`: the row whose band is closest vertically, then the closest key in it.
    private func keyRef(at point: CGPoint) -> KeyRef? {
        guard !caps.isEmpty else { return nil }
        func distance(_ value: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat {
            value < low ? low - value : (value > high ? value - high : 0)
        }
        let rowIndex = caps.indices.min { a, b in
            let fa = caps[a].first?.frame ?? .zero, fb = caps[b].first?.frame ?? .zero
            return distance(point.y, fa.minY, fa.maxY) < distance(point.y, fb.minY, fb.maxY)
        } ?? 0
        let row = caps[rowIndex]
        guard let index = row.indices.min(by: {
            distance(point.x, row[$0].frame.minX, row[$0].frame.maxX) < distance(point.x, row[$1].frame.minX, row[$1].frame.maxX)
        }) else { return nil }
        return KeyRef(row: rowIndex, index: index)
    }

    // MARK: - Touches

    private final class TouchState {
        enum Mode { case press, alternates, trackpad, delete, globe }
        var key: KeyRef?
        let startKind: KeyKind
        var mode: Mode
        var startPoint: CGPoint
        var lastX: CGFloat = 0
        var accumulatedX: CGFloat = 0
        var alternates: [String] = []
        var selectedAlternate = 0
        /// Set when the touch began on "123"/"ABC"/"#+=": the layer to go back to after sliding to a symbol.
        var returnLayer: KeyboardLayer?
        var timer: Task<Void, Never>?

        init(key: KeyRef, kind: KeyKind, mode: Mode, point: CGPoint) {
            self.key = key
            self.startKind = kind
            self.mode = mode
            self.startPoint = point
            self.lastX = point.x
        }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            // Rollover: a new touch commits the keys still held down, as fast typists expect.
            for (id, state) in touchStates where state.mode == .press && commitsOnRollover(state.startKind) {
                state.timer?.cancel()
                if let key = state.key, let cap = cap(key) { perform(cap.def.kind) }
                cap(state.key)?.isPressed = false
                touchStates[id] = nil
                preview.hide()
            }

            let point = touch.location(in: self)
            guard let ref = keyRef(at: point), let cap = cap(ref) else { continue }
            let kind = cap.def.kind
            let state = TouchState(key: ref, kind: kind, mode: .press, point: point)
            touchStates[ObjectIdentifier(touch)] = state
            feedback()

            switch kind {
            case .character(let c):
                showPreview(for: cap)
                if !KeyboardLayout.alternates(for: c).isEmpty {
                    state.timer = after(milliseconds: 420) { [weak self, weak state] in
                        guard let self, let state else { return }
                        self.beginAlternates(state)
                    }
                }
            case .shift:
                engine.tapShift()
                cap.isPressed = true
            case .delete:
                state.mode = .delete
                cap.isPressed = true
                engine.deleteBackward()
                startDeleteRepeat(state)
            case .layer(let layer):
                cap.isPressed = true
                state.returnLayer = engine.layer
                engine.switchLayer(layer)
            case .globe:
                state.mode = .globe
                cap.isPressed = true
                controller?.handleInputModeList(from: self, with: event ?? UIEvent())
            case .space:
                cap.isPressed = true
                state.timer = after(milliseconds: 450) { [weak self, weak state] in
                    guard let self, let state else { return }
                    self.beginTrackpad(state)
                }
            case .returnKey:
                cap.isPressed = true
            }
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            guard let state = touchStates[ObjectIdentifier(touch)] else { continue }
            let point = touch.location(in: self)
            switch state.mode {
            case .globe:
                controller?.handleInputModeList(from: self, with: event ?? UIEvent())
            case .trackpad:
                moveTrackpad(state, to: point.x)
            case .alternates:
                if let overlay {
                    state.selectedAlternate = preview.alternateIndex(at: convert(point, to: overlay))
                    preview.select(state.selectedAlternate)
                }
            case .delete:
                break
            case .press:
                if state.startKind == .space {
                    // Swiping along the space bar moves the cursor right away.
                    if abs(point.x - state.startPoint.x) > 14 { beginTrackpad(state) }
                    continue
                }
                // Slide onto another key: it's the one typed on release (also how "123 → symbol" slides work).
                let ref = keyRef(at: point)
                guard ref != state.key else { continue }
                cap(state.key)?.isPressed = false
                state.timer?.cancel()
                state.key = ref
                guard let cap = cap(ref) else { preview.hide(); continue }
                if case .character(let c) = cap.def.kind {
                    showPreview(for: cap)
                    if !KeyboardLayout.alternates(for: c).isEmpty {
                        state.timer = after(milliseconds: 420) { [weak self, weak state] in
                            guard let self, let state else { return }
                            self.beginAlternates(state)
                        }
                    }
                } else {
                    preview.hide()
                    if cap.def.kind == .returnKey || cap.def.kind == .space { cap.isPressed = true }
                }
            }
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            guard let state = touchStates.removeValue(forKey: ObjectIdentifier(touch)) else { continue }
            state.timer?.cancel()
            let endCap = cap(state.key)
            endCap?.isPressed = false
            preview.hide()

            switch state.mode {
            case .globe:
                controller?.handleInputModeList(from: self, with: event ?? UIEvent())
            case .trackpad:
                setTrackpadAppearance(false)
            case .alternates:
                if state.alternates.indices.contains(state.selectedAlternate) {
                    engine.type(state.alternates[state.selectedAlternate])
                }
            case .delete:
                break
            case .press:
                guard let endCap else { continue }
                switch endCap.def.kind {
                case .character, .space, .returnKey:
                    perform(endCap.def.kind)
                    // Slid from "123"/"ABC" to a symbol: type it and go back, like the system keyboard.
                    if let layer = state.returnLayer, endCap.def.isCharacter {
                        engine.switchLayer(layer)
                    }
                default:
                    break // shift, layer and delete act on touch-down
                }
            }
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            guard let state = touchStates.removeValue(forKey: ObjectIdentifier(touch)) else { continue }
            state.timer?.cancel()
            cap(state.key)?.isPressed = false
            if state.mode == .trackpad { setTrackpadAppearance(false) }
            preview.hide()
        }
    }

    private func commitsOnRollover(_ kind: KeyKind) -> Bool {
        switch kind {
        case .character, .space: true
        default: false
        }
    }

    // MARK: - Actions

    /// What a tap on a key does (also used by VoiceOver).
    private func perform(_ kind: KeyKind) {
        switch kind {
        case .character(let c): engine.type(c)
        case .space: engine.typeSpace()
        case .returnKey: engine.typeReturn()
        case .delete: engine.deleteBackward()
        case .shift: engine.tapShift()
        case .layer(let layer): engine.switchLayer(layer)
        case .globe: controller?.advanceToNextInputMode()
        }
    }

    private func startDeleteRepeat(_ state: TouchState) {
        state.timer = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            var count = 0
            while !Task.isCancelled, let self {
                if count < 14 { self.engine.deleteBackward() } else { self.engine.deleteWordBackward() }
                self.feedback()
                count += 1
                try? await Task.sleep(for: .milliseconds(count < 14 ? 85 : 230))
            }
        }
    }

    private func beginAlternates(_ state: TouchState) {
        guard state.mode == .press, let cap = cap(state.key), case .character(let c) = cap.def.kind, let overlay else { return }
        let uppercase = engine.layer == .letters && engine.shift != .off
        state.alternates = KeyboardLayout.alternates(for: c).map { uppercase ? $0.uppercased() : $0 }
        guard !state.alternates.isEmpty else { return }
        state.mode = .alternates
        state.selectedAlternate = 0
        preview.showAlternates(state.alternates, keyFrame: cap.convert(cap.bounds, to: overlay), in: overlay.bounds)
        preview.select(0)
        feedback()
    }

    private func beginTrackpad(_ state: TouchState) {
        guard state.mode == .press else { return }
        state.timer?.cancel()
        state.mode = .trackpad
        state.accumulatedX = 0
        cap(state.key)?.isPressed = false
        setTrackpadAppearance(true)
        feedback()
    }

    private func moveTrackpad(_ state: TouchState, to x: CGFloat) {
        state.accumulatedX += x - state.lastX
        state.lastX = x
        let step: CGFloat = 9
        let offset = Int(state.accumulatedX / step)
        guard offset != 0 else { return }
        state.accumulatedX -= CGFloat(offset) * step
        engine.moveCursor(by: offset)
    }

    private func setTrackpadAppearance(_ on: Bool) {
        UIView.animate(withDuration: 0.15) {
            for cap in self.caps.joined() { cap.contentHidden = on }
        }
    }

    private func showPreview(for cap: KeyCapView) {
        guard let overlay, case .character = cap.def.kind else { return }
        preview.show(cap.displayText, keyFrame: cap.convert(cap.bounds, to: overlay), in: overlay.bounds)
    }

    private func feedback() {
        UIDevice.current.playInputClick()
        if engine.preferences.keyHaptics, controller?.hasFullAccess == true {
            haptics.impactOccurred(intensity: 0.6)
        }
    }

    private func after(milliseconds: Int, _ action: @escaping @MainActor () -> Void) -> Task<Void, Never> {
        Task {
            try? await Task.sleep(for: .milliseconds(milliseconds))
            guard !Task.isCancelled else { return }
            action()
        }
    }

    static func title(for type: UIReturnKeyType) -> String {
        switch type {
        case .go: "go"
        case .google, .yahoo, .search: "search"
        case .join: "join"
        case .next: "next"
        case .route: "route"
        case .send: "send"
        case .done: "done"
        case .continue: "continue"
        case .emergencyCall: "call"
        default: "return"
        }
    }
}

// MARK: - Key cap

/// One drawn key.
@MainActor
final class KeyCapView: UIView {
    let def: KeyDef
    var onAccessibilityActivate: (() -> Void)?

    private let label = UILabel()
    private let icon = UIImageView()
    private var shift: TypingEngine.Shift = .off
    private var returnIsPrimary = false
    private var enabled = true

    var isPressed = false { didSet { if isPressed != oldValue { updateColors() } } }
    var contentHidden = false {
        didSet { label.alpha = contentHidden ? 0 : 1; icon.alpha = contentHidden ? 0 : 1 }
    }

    init(def: KeyDef) {
        self.def = def
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        layer.cornerRadius = 8.5
        layer.cornerCurve = .continuous
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.3
        layer.shadowRadius = 0
        layer.shadowOffset = CGSize(width: 0, height: 1)
        label.textAlignment = .center
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.6
        icon.contentMode = .center
        icon.tintColor = .label
        addSubview(label)
        addSubview(icon)
        isAccessibilityElement = true
        accessibilityTraits = .keyboardKey
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        label.frame = bounds.insetBy(dx: 3, dy: 0)
        icon.frame = bounds
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: layer.cornerRadius).cgPath
    }

    override func accessibilityActivate() -> Bool {
        onAccessibilityActivate?()
        return true
    }

    /// The text a key preview shows.
    var displayText: String { label.text ?? "" }

    func update(shift: TypingEngine.Shift, returnTitle: String, returnIsPrimary: Bool, returnEnabled: Bool) {
        self.shift = shift
        self.returnIsPrimary = returnIsPrimary
        enabled = def.kind == .returnKey ? returnEnabled : true
        label.text = nil
        icon.image = nil
        let symbolConfig = UIImage.SymbolConfiguration(pointSize: 18, weight: .regular)
        switch def.kind {
        case .character(let c):
            let isLetter = c.count == 1 && c.first!.isLetter
            label.text = isLetter && shift != .off ? c.uppercased() : c
            label.font = .systemFont(ofSize: isLetter ? 24 : 22, weight: .regular)
            accessibilityLabel = label.text
        case .shift:
            let name = switch shift {
            case .off: "shift"
            case .on: "shift.fill"
            case .locked: "capslock.fill"
            }
            icon.image = UIImage(systemName: name, withConfiguration: symbolConfig)
            accessibilityLabel = shift == .locked ? "Caps Lock" : "Shift"
        case .delete:
            icon.image = UIImage(systemName: "delete.left", withConfiguration: symbolConfig)
            accessibilityLabel = "Delete"
        case .layer(let layer):
            label.text = switch layer {
            case .letters: "ABC"
            case .numbers: "123"
            case .symbols: "#+="
            }
            label.font = .systemFont(ofSize: 16)
            accessibilityLabel = switch layer {
            case .letters: "Letters"
            case .numbers: "Numbers"
            case .symbols: "Symbols"
            }
        case .globe:
            icon.image = UIImage(systemName: "globe", withConfiguration: symbolConfig)
            accessibilityLabel = "Next keyboard"
        case .space:
            label.text = "space"
            label.font = .systemFont(ofSize: 16)
            accessibilityLabel = "Space"
        case .returnKey:
            label.text = returnTitle
            label.font = .systemFont(ofSize: 16)
            accessibilityLabel = returnTitle
        }
        updateColors()
    }

    private var isFunctionKey: Bool {
        switch def.kind {
        case .character, .space: false
        default: true
        }
    }

    private func updateColors() {
        let shiftActive = def.kind == .shift && shift != .off
        let fill: UIColor
        var foreground = UIColor.label
        if def.kind == .returnKey, returnIsPrimary, enabled {
            fill = isPressed ? Self.functionFill : .systemBlue
            foreground = isPressed ? .label : .white
        } else if shiftActive {
            fill = Self.letterFill
        } else if isFunctionKey {
            fill = isPressed ? Self.letterFill : Self.functionFill
        } else {
            // Letters show a preview instead; space dims like a function key.
            fill = isPressed ? Self.functionFill : Self.letterFill
        }
        backgroundColor = fill
        label.textColor = enabled ? foreground : .tertiaryLabel
        icon.tintColor = foreground
    }

    static let letterFill = UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 0.42, alpha: 1) : .white }
    static let functionFill = UIColor {
        $0.userInterfaceStyle == .dark ? UIColor(white: 0.27, alpha: 1) : UIColor(red: 0.68, green: 0.70, blue: 0.74, alpha: 1)
    }
}

// MARK: - Key preview

/// The bubble above a pressed letter, and the accent picker on long press.
@MainActor
final class KeyPreviewView: UIView {
    private let shape = CAShapeLayer()
    private let label = UILabel()
    private var cells: [UILabel] = []
    private var cellFrames: [CGRect] = []

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        isHidden = true
        layer.addSublayer(shape)
        shape.shadowColor = UIColor.black.cgColor
        shape.shadowOpacity = 0.28
        shape.shadowRadius = 3
        shape.shadowOffset = CGSize(width: 0, height: 1)
        label.textAlignment = .center
        label.font = .systemFont(ofSize: 34, weight: .regular)
        label.textColor = .label
        addSubview(label)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ text: String, keyFrame: CGRect, in bounds: CGRect) {
        clearCells()
        frame = bounds
        let bubbleWidth = keyFrame.width + 20
        let bubbleHeight = keyFrame.height + 10
        var bubble = CGRect(x: keyFrame.midX - bubbleWidth / 2, y: keyFrame.minY - bubbleHeight + 4,
                            width: bubbleWidth, height: bubbleHeight)
        bubble.origin.x = min(max(bubble.minX, bounds.minX + 1), bounds.maxX - bubbleWidth - 1)
        bubble.origin.y = max(bubble.minY, bounds.minY)
        drawShape(bubble: bubble, keyFrame: keyFrame)
        label.isHidden = false
        label.text = text
        label.frame = bubble.offsetBy(dx: 0, dy: -2)
        isHidden = false
    }

    func showAlternates(_ items: [String], keyFrame: CGRect, in bounds: CGRect) {
        clearCells()
        frame = bounds
        label.isHidden = true
        let cellWidth = max(keyFrame.width, 30)
        let cellHeight = keyFrame.height + 6
        let width = CGFloat(items.count) * cellWidth + 8
        var panel = CGRect(x: keyFrame.minX - 4, y: keyFrame.minY - cellHeight - 12, width: width, height: cellHeight + 8)
        // Open leftward for keys on the right half.
        if keyFrame.midX > bounds.midX { panel.origin.x = keyFrame.maxX + 4 - width }
        panel.origin.x = min(max(panel.minX, bounds.minX + 1), bounds.maxX - width - 1)
        panel.origin.y = max(panel.minY, bounds.minY)
        drawShape(bubble: panel, keyFrame: keyFrame)

        let ordered = keyFrame.midX > bounds.midX ? Array(items.reversed()) : items
        cellFrames = []
        for (i, item) in ordered.enumerated() {
            let cell = UILabel()
            cell.text = item
            cell.textAlignment = .center
            cell.font = .systemFont(ofSize: 26)
            cell.layer.cornerRadius = 6
            cell.layer.cornerCurve = .continuous
            cell.clipsToBounds = true
            let frame = CGRect(x: panel.minX + 4 + CGFloat(i) * cellWidth, y: panel.minY + 4, width: cellWidth, height: cellHeight)
            cell.frame = frame
            cellFrames.append(frame)
            addSubview(cell)
            cells.append(cell)
        }
        reversed = keyFrame.midX > bounds.midX
        isHidden = false
    }

    /// Cells are drawn reversed on the right half; indexes always refer to the original order.
    private var reversed = false

    func alternateIndex(at point: CGPoint) -> Int {
        guard let first = cellFrames.first else { return 0 }
        let visual = min(max(Int((point.x - first.minX) / first.width), 0), cellFrames.count - 1)
        return reversed ? cellFrames.count - 1 - visual : visual
    }

    func select(_ index: Int) {
        let visual = reversed ? cells.count - 1 - index : index
        for (i, cell) in cells.enumerated() {
            let selected = i == visual
            cell.backgroundColor = selected ? .systemBlue : .clear
            cell.textColor = selected ? .white : .label
        }
    }

    func hide() {
        isHidden = true
        clearCells()
    }

    private func clearCells() {
        cells.forEach { $0.removeFromSuperview() }
        cells = []
        cellFrames = []
    }

    private func drawShape(bubble: CGRect, keyFrame: CGRect) {
        let path = UIBezierPath(roundedRect: bubble, cornerRadius: 10)
        let stem = CGRect(x: keyFrame.minX, y: bubble.maxY - 10, width: keyFrame.width, height: keyFrame.maxY - bubble.maxY + 10)
        if stem.height > 0 { path.append(UIBezierPath(roundedRect: stem, cornerRadius: 8.5)) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shape.frame = bounds
        shape.path = path.cgPath
        shape.fillColor = KeyCapView.letterFill.resolvedColor(with: traitCollection).cgColor
        CATransaction.commit()
    }
}
