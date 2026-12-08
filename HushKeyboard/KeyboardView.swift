import SwiftUI
import UIKit

struct KeyboardView: View {
    let model: KeyboardModel

    var body: some View {
        VStack(spacing: 8) {
            Text(model.statusText)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .frame(maxWidth: .infinity, minHeight: 34)
                .contentTransition(.opacity)
                .animation(.snappy, value: model.statusText)

            ZStack {
                MicButton(display: model.display, action: model.micTapped)

                // Cancel (while listening) on the left, Undo (after an insertion) on the right.
                HStack {
                    if model.display == .listening {
                        SmallCircleButton(systemImage: "xmark", label: "Cancel dictation", action: model.cancelTapped)
                            .transition(.scale.combined(with: .opacity))
                    }
                    Spacer()
                    if model.lastInsertion != nil, model.display == .ready {
                        SmallCircleButton(systemImage: "arrow.uturn.backward", label: "Undo dictation", action: model.undoTapped)
                            .transition(.scale.combined(with: .opacity))
                    }
                }
                .padding(.horizontal, 24)
            }
            .animation(.snappy, value: model.display)
            .animation(.snappy, value: model.lastInsertion)

            HStack(spacing: 6) {
                if model.needsGlobe, let controller = model.controller {
                    GlobeKey(controller: controller)
                        .frame(width: 46)
                }
                KeyButton(action: { model.insert(" ") }) {
                    Text("space")
                }
                DeleteKey(action: model.deleteBackward)
                    .frame(width: 56)
                KeyButton(action: { model.insert("\n") }) {
                    Text(model.returnKeyTitle)
                }
                .frame(width: 84)
            }
            .frame(height: 44)
        }
        .padding(.horizontal, 6)
        .padding(.top, 6)
        .padding(.bottom, 4)
    }
}

/// Round mic when ready; a wide red "Done" pill while listening; a spinner while working.
private struct MicButton: View {
    let display: KeyboardModel.DisplayState
    let action: () -> Void
    @State private var pulse = false

    private var listening: Bool { display == .listening }
    private var busy: Bool {
        switch display {
        case .waiting, .transcribing, .cleaning: true
        default: false
        }
    }
    private var enabled: Bool {
        switch display {
        case .ready, .listening, .noSession, .needsFullAccess: true
        default: false
        }
    }

    var body: some View {
        Button(action: action) {
            ZStack {
                Capsule()
                    .fill(listening ? Color.red : Color.accentColor)
                    .frame(width: listening ? 150 : 84, height: 84)
                    .shadow(color: (listening ? Color.red : Color.accentColor).opacity(0.35), radius: 10, y: 3)
                    .scaleEffect(listening && pulse ? 1.04 : 1)
                if busy {
                    ProgressView().tint(.white).controlSize(.large)
                } else if listening {
                    Label("Done", systemImage: "checkmark")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.white)
                } else {
                    Image(systemName: display == .needsFullAccess ? "lock.fill" : "mic.fill")
                        .font(.system(size: 32, weight: .semibold))
                        .foregroundStyle(.white)
                }
            }
            .frame(height: 92)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled || busy ? 1 : 0.4)
        .onChange(of: listening, initial: true) { _, listening in
            withAnimation(listening ? .easeInOut(duration: 0.8).repeatForever() : .default) { pulse = listening }
        }
        .accessibilityLabel(listening ? "Done dictating" : "Start dictation")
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
                .frame(width: 44, height: 44)
                .background(keyFill, in: Circle())
                .shadow(color: .black.opacity(0.2), radius: 0, y: 1)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

private let keyFill = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 0.42, alpha: 1) : .white })

private struct KeyButton<Label: View>: View {
    let action: () -> Void
    @ViewBuilder let label: Label

    var body: some View {
        Button(action: action) {
            label
                .font(.system(size: 16))
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(keyFill, in: .rect(cornerRadius: 8))
                .shadow(color: .black.opacity(0.25), radius: 0, y: 1)
        }
        .buttonStyle(.plain)
    }
}

/// Deletes once on touch, then repeats while held.
private struct DeleteKey: View {
    let action: () -> Void
    @State private var repeatTask: Task<Void, Never>?

    var body: some View {
        Image(systemName: "delete.left")
            .font(.system(size: 18))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(keyFill, in: .rect(cornerRadius: 8))
            .shadow(color: .black.opacity(0.25), radius: 0, y: 1)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        guard repeatTask == nil else { return }
                        action()
                        repeatTask = Task {
                            try? await Task.sleep(for: .milliseconds(450))
                            while !Task.isCancelled {
                                action()
                                try? await Task.sleep(for: .milliseconds(80))
                            }
                        }
                    }
                    .onEnded { _ in
                        repeatTask?.cancel()
                        repeatTask = nil
                    }
            )
            .accessibilityLabel("Delete")
            .accessibilityAddTraits(.isButton)
    }
}

/// The system globe key: tap to switch keyboards, hold for the keyboard list.
private struct GlobeKey: UIViewRepresentable {
    let controller: UIInputViewController

    func makeUIView(context: Context) -> UIButton {
        var config = UIButton.Configuration.plain()
        config.image = UIImage(systemName: "globe")
        config.baseForegroundColor = .label
        config.background.backgroundColor = UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 0.42, alpha: 1) : .white }
        config.background.cornerRadius = 8
        let button = UIButton(configuration: config)
        button.addTarget(controller, action: #selector(UIInputViewController.handleInputModeList(from:with:)), for: .allTouchEvents)
        button.accessibilityLabel = "Next keyboard"
        return button
    }

    func updateUIView(_ uiView: UIButton, context: Context) {}
}
