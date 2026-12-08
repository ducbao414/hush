import UIKit
import WebKit

/// Records audio inside the keyboard through a tiny web view's `getUserMedia`, so the Hush app doesn't
/// have to hold the mic (no orange dot while idle, no trip to the app to start dictating).
///
/// Keyboards can't use AVAudioSession's mic, but WebKit captures in its own process. This is the
/// workaround Raycast's keyboard popularized (Nov 2026); Apple may close it in any iOS update. The
/// previous design (the app holds the mic) is kept on the `legacy/app-mic` branch.
@MainActor
final class WebMic: NSObject {
    enum State: Equatable { case idle, starting, recording, finishing }

    private(set) var state: State = .idle { didSet { if state != oldValue { onChange?() } } }
    var onChange: (() -> Void)?

    private let webView: WKWebView
    private var pageLoaded = false
    private var pendingStart = false
    private var finishContinuation: CheckedContinuation<Result<Data, WebMicError>, Never>?
    private var startFailure: ((String) -> Void)?

    struct WebMicError: Error { var message: String }
    static let canceled = "Canceled"

    override init() {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        let controller = WKUserContentController()
        config.userContentController = controller
        webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 1, height: 1), configuration: config)
        super.init()
        controller.add(WeakHandler(self), name: "hush")
        webView.uiDelegate = self
        webView.navigationDelegate = self
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.alpha = 0.01 // effectively invisible, but still "on screen" so WebKit doesn't throttle it
        webView.isUserInteractionEnabled = false
        // An https origin makes it a secure context, which getUserMedia requires. Nothing is fetched.
        webView.loadHTMLString(Self.page, baseURL: URL(string: "https://keyboard.hush.local/"))
    }

    /// The web view must be in the view hierarchy to capture.
    func attach(to view: UIView) {
        guard webView.superview !== view else { return }
        view.addSubview(webView)
    }

    func start(onFailure: @escaping (String) -> Void) {
        guard state == .idle else { return }
        startFailure = onFailure
        state = .starting
        if pageLoaded { run("hushStart()") } else { pendingStart = true }
    }

    /// Stops and returns the recording (audio/mp4 from Safari's MediaRecorder).
    func stop() async -> Result<Data, WebMicError> {
        guard state == .recording || state == .starting else { return .failure(.init(message: "Not recording")) }
        state = .finishing
        return await withCheckedContinuation { continuation in
            finishContinuation = continuation
            run("hushStop()")
        }
    }

    func cancel() {
        run("hushCancel()")
        pendingStart = false
        state = .idle
        finishContinuation?.resume(returning: .failure(.init(message: Self.canceled)))
        finishContinuation = nil
    }

    private func run(_ script: String) {
        webView.evaluateJavaScript(script, completionHandler: nil)
    }

    fileprivate func receive(_ body: Any) {
        guard let message = body as? [String: Any], let type = message["type"] as? String else { return }
        switch type {
        case "started":
            state = .recording
        case "audio":
            let data = (message["data"] as? String).flatMap { Data(base64Encoded: $0) } ?? Data()
            state = .idle
            finishContinuation?.resume(returning: data.isEmpty ? .failure(.init(message: "No audio")) : .success(data))
            finishContinuation = nil
        case "error":
            let text = message["message"] as? String ?? "Unknown error"
            let wasStarting = state == .starting
            state = .idle
            if wasStarting { startFailure?(text) }
            finishContinuation?.resume(returning: .failure(.init(message: text)))
            finishContinuation = nil
        default:
            break
        }
    }

    private static let page = """
    <!doctype html><html><body><script>
    let rec = null, stream = null, chunks = [], canceled = false;
    const post = (m) => window.webkit.messageHandlers.hush.postMessage(m);
    async function hushStart() {
      try {
        canceled = false;
        stream = await navigator.mediaDevices.getUserMedia({ audio: { channelCount: 1, echoCancellation: false, noiseSuppression: false, autoGainControl: true } });
        const type = MediaRecorder.isTypeSupported('audio/mp4') ? 'audio/mp4' : '';
        rec = new MediaRecorder(stream, type ? { mimeType: type, audioBitsPerSecond: 64000 } : undefined);
        chunks = [];
        rec.ondataavailable = (e) => { if (e.data && e.data.size) chunks.push(e.data); };
        rec.onstop = async () => {
          stream.getTracks().forEach((t) => t.stop());
          if (canceled) return;
          const bytes = new Uint8Array(await new Blob(chunks, { type: rec.mimeType }).arrayBuffer());
          let s = '';
          for (let i = 0; i < bytes.length; i += 0x8000) s += String.fromCharCode.apply(null, bytes.subarray(i, i + 0x8000));
          post({ type: 'audio', mime: rec.mimeType, data: btoa(s) });
        };
        rec.start(1000);
        post({ type: 'started' });
      } catch (e) {
        post({ type: 'error', message: (e && e.name ? e.name + ': ' : '') + (e && e.message ? e.message : String(e)) });
      }
    }
    function hushStop() { if (rec && rec.state !== 'inactive') rec.stop(); else post({ type: 'error', message: 'Recorder not running' }); }
    function hushCancel() { canceled = true; if (rec && rec.state !== 'inactive') rec.stop(); else if (stream) stream.getTracks().forEach((t) => t.stop()); }
    </script></body></html>
    """
}

extension WebMic: WKUIDelegate, WKNavigationDelegate {
    /// Grant the page's mic request (it's our own page); iOS still applies its own permission.
    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
                 decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void) {
        decisionHandler(.grant)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        pageLoaded = true
        if pendingStart {
            pendingStart = false
            run("hushStart()")
        }
    }
}

/// WKUserContentController retains its handlers; this avoids a retain cycle with the web view.
private final class WeakHandler: NSObject, WKScriptMessageHandler {
    weak var target: WebMic?
    init(_ target: WebMic) { self.target = target }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        MainActor.assumeIsolated { target?.receive(message.body) }
    }
}
