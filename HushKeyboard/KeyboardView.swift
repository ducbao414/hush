import SwiftUI
import UIKit

/// The whole keyboard: a top bar (suggestions, notices, Undo, the mic) above the QWERTY keys.
/// While dictating, a panel with Done/Cancel replaces the keys.
struct KeyboardView: View {
    let model: KeyboardModel
    let engine: TypingEngine
    let keysView: KeysView

    static func topBarHeight(_ metrics: KeyMetrics) -> CGFloat { metrics == .landscape ? 38 : 46 }

    var body: some View {
        VStack(spacing: 0) {
            TopBar(model: model, engine: engine)
                .frame(height: Self.topBarHeight(engine.metrics))
            ZStack {
                KeysRepresentable(view: keysView)
                    .opacity(model.isDictating ? 0 : 1)
                    .allowsHitTesting(!model.isDictating)
                if model.isDictating {
                    DictationPanel(model: model)
                        .transition(.opacity)
                }
            }
            .frame(height: engine.metrics.height(rows: 4))
        }
        .animation(.snappy(duration: 0.2), value: model.isDictating)
    }
}

private struct KeysRepresentable: UIViewRepresentable {
    let view: KeysView
    func makeUIView(context: Context) -> KeysView { view }
    func updateUIView(_ uiView: KeysView, context: Context) {}
}

// MARK: - Top bar

private struct TopBar: View {
    let model: KeyboardModel
    let engine: TypingEngine

    var body: some View {
        HStack(spacing: 4) {
            Group {
                if let banner = model.banner {
                    Text(banner)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                        .padding(.horizontal, 8)
                        .transition(.opacity)
                } else if model.isDictating {
                    Color.clear
                } else if model.lastInsertion != nil, engine.suggestions.allSatisfy({ $0.kind == .prediction }) {
                    // Right after a dictation, Undo matters more than guessing the next word.
                    Button(action: model.undoTapped) {
                        Label("Undo dictation", systemImage: "arrow.uturn.backward")
                            .font(.subheadline)
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(Color(uiColor: KeyCapView.letterFill), in: Capsule())
                    }
                    .buttonStyle(.plain)
                } else if !engine.suggestions.isEmpty {
                    SuggestionStrip(engine: engine)
                } else if model.display == .needsFullAccess {
                    // Spelling suggestions still win while typing; between words, say why the mic is locked.
                    Text("To dictate, turn on **Allow Full Access** in Settings › Apps › Hush › Keyboards.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                        .padding(.horizontal, 8)
                } else {
                    Color.clear
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(.snappy(duration: 0.15), value: model.banner)

            if !model.isDictating {
                TopMicButton(model: model)
                    .padding(.trailing, 6)
            }
        }
    }
}

private struct SuggestionStrip: View {
    let engine: TypingEngine

    var body: some View {
        let items = engine.suggestions
        let hasCorrection = items.contains { $0.kind == .autocorrection }
        HStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                if index > 0 {
                    Rectangle().fill(.separator).frame(width: 1, height: 22)
                }
                // The whole cell is the tap target, not just the word. A keyboard ignores touches on fully
                // transparent pixels (whatever SwiftUI's content shape says), hence the near-invisible fill.
                Text(item.kind == .typed && hasCorrection ? "“\(item.text)”" : item.text)
                    .font(.system(size: 16))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 4)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background {
                        if item.kind == .autocorrection {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color(uiColor: KeyCapView.letterFill))
                                .padding(.vertical, 5)
                                .padding(.horizontal, 2)
                        }
                    }
                    .background(Color.black.opacity(0.011))
                    .contentShape(Rectangle())
                    .onTapGesture {
                        UIDevice.current.playInputClick()
                        engine.select(item)
                    }
                    .accessibilityAddTraits(.isButton)
            }
        }
        .padding(.leading, 4)
    }
}

/// The mic in the top bar: starts a dictation (or opens Hush when no session is running).
private struct TopMicButton: View {
    let model: KeyboardModel

    private var dimmed: Bool {
        if case .notReady = model.display { return true }
        return false
    }

    var body: some View {
        Button(action: model.micTapped) {
            Image(systemName: model.display == .needsFullAccess ? "lock.fill" : "mic.fill")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 38, height: 38)
                .background(Circle().fill(Color.accentColor))
                .opacity(dimmed ? 0.45 : 1)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(model.display == .needsFullAccess ? "Allow Full Access to dictate" : "Start dictation")
    }
}

// MARK: - Dictation panel

private struct DictationPanel: View {
    let model: KeyboardModel

    var body: some View {
        VStack(spacing: 14) {
            Text(model.dictationStatus)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .contentTransition(.opacity)
                .animation(.snappy, value: model.dictationStatus)

            ZStack {
                MicButton(display: model.display, action: model.micTapped)
                HStack {
                    if model.display == .listening {
                        SmallCircleButton(systemImage: "xmark", label: "Cancel dictation", action: model.cancelTapped)
                            .transition(.scale.combined(with: .opacity))
                    }
                    Spacer()
                }
                .padding(.horizontal, 28)
            }
            .animation(.snappy, value: model.display)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// A wide red "Done" pill while listening; a spinner while working.
private struct MicButton: View {
    let display: KeyboardModel.DisplayState
    let action: () -> Void
    @State private var pulse = false

    private var listening: Bool { display == .listening }

    var body: some View {
        Button(action: action) {
            ZStack {
                Capsule()
                    .fill(listening ? Color.red : Color.accentColor)
                    .frame(width: listening ? 160 : 88, height: 88)
                    .shadow(color: (listening ? Color.red : Color.accentColor).opacity(0.35), radius: 10, y: 3)
                    .scaleEffect(listening && pulse ? 1.04 : 1)
                if listening {
                    Label("Done", systemImage: "checkmark")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.white)
                } else {
                    ProgressView().tint(.white).controlSize(.large)
                }
            }
            .frame(height: 96)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!listening)
        .onChange(of: listening, initial: true) { _, listening in
            withAnimation(listening ? .easeInOut(duration: 0.8).repeatForever() : .default) { pulse = listening }
        }
        .accessibilityLabel(listening ? "Done dictating" : "Working")
    }
}

private struct SmallCircleButton: View {
    let systemImage: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(width: 46, height: 46)
                .background(Color(uiColor: KeyCapView.letterFill), in: Circle())
                .shadow(color: .black.opacity(0.2), radius: 0, y: 1)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}
