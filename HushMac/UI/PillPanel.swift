import AppKit
import SwiftUI

/// The floating pill at the bottom of the screen while dictating. A non-activating panel: it never
/// takes focus, so the text still goes where you were typing, and clicks pass through it.
@MainActor
final class PillPanel {
    private let panel: NSPanel

    init(dictation: MacDictation) {
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 64),
            styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: true
        )
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.contentView = NSHostingView(rootView: PillView(dictation: dictation))
    }

    func show() {
        // The screen you're working on: the one with the mouse.
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        if let area = screen?.visibleFrame {
            let size = panel.frame.size
            panel.setFrameOrigin(NSPoint(x: area.midX - size.width / 2, y: area.minY + 24))
        }
        panel.orderFrontRegardless()
    }

    func hide() {
        panel.orderOut(nil)
    }
}

private struct PillView: View {
    let dictation: MacDictation

    var body: some View {
        HStack(spacing: 10) {
            content
        }
        .font(.system(size: 13, weight: .medium))
        .padding(.horizontal, 16)
        .frame(height: 40)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.12)))
        .shadow(color: .black.opacity(0.25), radius: 8, y: 3)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.snappy(duration: 0.2), value: dictation.state)
    }

    @ViewBuilder
    private var content: some View {
        if let notice = dictation.notice, dictation.state == .idle {
            Text(notice)
                .lineLimit(2)
                .multilineTextAlignment(.center)
        } else {
            switch dictation.state {
            case .recording:
                Circle().fill(.red).frame(width: 8, height: 8)
                LevelBars(level: dictation.level)
                Text("Listening… tap \(dictation.settings.triggerKey.shortName) to finish, Esc to cancel")
                    .foregroundStyle(.secondary)
            case .transcribing:
                ProgressView().controlSize(.small)
                Text("Transcribing…")
            case .cleaning:
                ProgressView().controlSize(.small)
                Text("Cleaning up…")
            case .idle:
                EmptyView()
            }
        }
    }
}

/// A small live level meter.
private struct LevelBars: View {
    let level: Float
    private let weights: [Float] = [0.55, 0.8, 1, 0.8, 0.55]

    var body: some View {
        HStack(spacing: 2.5) {
            ForEach(weights.indices, id: \.self) { index in
                Capsule()
                    .fill(.primary)
                    .frame(width: 3, height: CGFloat(4 + 14 * min(1, level * weights[index] * 1.3)))
            }
        }
        .frame(height: 18)
        .animation(.linear(duration: 0.08), value: level)
    }
}
