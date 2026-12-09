import SwiftUI
import UIKit

/// The Hush keyboard: a full QWERTY keyboard plus a dictation mic.
/// Recording happens in a web view (`WebMic`); transcription and next-word prediction run in the Hush
/// app (keyboard memory is tight), which hands back text through `KeyboardBridge`.
final class KeyboardViewController: UIInputViewController {
    private lazy var model = KeyboardModel(controller: self)
    private lazy var engine = TypingEngine { [weak self] in self?.textDocumentProxy }
    private lazy var keysView: KeysView = {
        let view = KeysView(engine: engine)
        view.controller = self
        return view
    }()
    /// Above everything, for key previews that rise over the top bar.
    private let overlay = UIView()
    private var heightConstraint: NSLayoutConstraint?

    override func viewDidLoad() {
        super.viewDidLoad()
        engine.onKeysChanged = { [weak self] in self?.keysView.reload() }
        engine.onEdit = { [weak self] in self?.model.refreshTraits() }
        engine.onPredictionNeeded = { [weak self] text in self?.model.requestPredictions(for: text) }
        model.onPredictions = { [weak self] words, text in self?.engine.setPredictions(words, for: text) }
        model.onInserted = { [weak self] in
            self?.engine.resetWordState()
            self?.engine.refresh()
        }

        let host = UIHostingController(rootView: KeyboardView(model: model, engine: engine, keysView: keysView))
        host.view.backgroundColor = .clear
        host.view.translatesAutoresizingMaskIntoConstraints = false
        addChild(host)
        view.addSubview(host.view)

        overlay.isUserInteractionEnabled = false
        overlay.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(overlay)
        keysView.overlay = overlay

        let height = host.view.heightAnchor.constraint(equalToConstant: totalHeight)
        height.priority = .init(999)
        heightConstraint = height
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            overlay.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            overlay.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            overlay.topAnchor.constraint(equalTo: view.topAnchor),
            overlay.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            height,
        ])
        host.didMove(toParent: self)

        registerForTraitChanges([UITraitVerticalSizeClass.self]) { (self: Self, _) in
            self.updateMetrics()
        }
        updateMetrics()
        loadLexicon()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if hasFullAccess { engine.preferences = KeyboardBridge.readTypingPreferences() }
        model.activate()
        refreshAll()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // The system delays touches near the screen edges (for its own gestures), which makes the bottom
        // row feel laggy. Keyboards commonly opt out like this.
        view.window?.gestureRecognizers?.forEach { $0.delaysTouchesBegan = false }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        model.deactivate()
    }

    override func textDidChange(_ textInput: (any UITextInput)?) {
        super.textDidChange(textInput)
        refreshAll()
    }

    override func selectionDidChange(_ textInput: (any UITextInput)?) {
        super.selectionDidChange(textInput)
        engine.resetWordState()
        engine.refresh()
    }

    private func refreshAll() {
        model.refreshTraits()
        engine.needsGlobe = needsInputModeSwitchKey
        engine.refresh()
    }

    private var totalHeight: CGFloat {
        KeyboardView.topBarHeight(engine.metrics) + engine.metrics.height(rows: 4)
    }

    private func updateMetrics() {
        engine.metrics = traitCollection.verticalSizeClass == .compact ? .landscape : .portrait
        heightConstraint?.constant = totalHeight
        keysView.setNeedsLayout()
    }

    /// Text replacements and contact names, so autocorrect uses them and leaves names alone.
    private func loadLexicon() {
        // UIKit calls this back on a background queue, so the closure must not be main-actor isolated.
        // The SDK marks UILexicon main-actor only, so carry it over (it's immutable) and read it there.
        let completion: @Sendable (UILexicon) -> Void = { [weak self] lexicon in
            let box = LexiconBox(lexicon: lexicon)
            Task { @MainActor in
                let entries = box.lexicon.entries.map { (userInput: $0.userInput, documentText: $0.documentText) }
                self?.engine.corrector.load(entries)
            }
        }
        requestSupplementaryLexicon(completion: completion)
    }
}

/// Moves the system's (immutable) lexicon from UIKit's callback queue to the main actor.
private struct LexiconBox: @unchecked Sendable {
    let lexicon: UILexicon
}
