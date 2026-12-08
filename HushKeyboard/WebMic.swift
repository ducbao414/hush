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

    private var webView: WKWebView?
    private var pageLoaded = false
    private var pendingStart = false
    private var finishContinuation: CheckedContinuation<Result<Data, WebMicError>, Never>?
    private var startFailure: ((String) -> Void)?

    struct WebMicError: Error { var message: String }
    static let canceled = "Canceled"

    /// Puts a fresh web view in `view` (it must be in the view hierarchy to capture). A web view kept
    /// across the keyboard being hidden can come back with a dead mic stream (WebKit interrupts capture
    /// when the host app goes to the background), so the keyboard calls this each time it appears.
    func prepare(in view: UIView) {
        if let webView {
            if webView.superview !== view { view.addSubview(webView) }
            return
        }
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.userContentController.add(WeakHandler(self), name: "hush")
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 1, height: 1), configuration: config)
        webView.uiDelegate = self
        webView.navigationDelegate = self
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.alpha = 0.01 // effectively invisible, but still "on screen" so WebKit doesn't throttle it
        webView.isUserInteractionEnabled = false
        // An https origin makes it a secure context, which getUserMedia requires. Nothing is fetched.
        webView.loadHTMLString(Self.page, baseURL: URL(string: "https://keyboard.hush.local/"))
        view.addSubview(webView)
        self.webView = webView
        pageLoaded = false
    }

    /// Stops any recording and releases the web view (and its WebKit process).
    func tearDown() {
        cancel()
        guard let webView else { return }
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "hush")
        webView.removeFromSuperview()
        self.webView = nil
        pageLoaded = false
    }

    func start(onFailure: @escaping (String) -> Void) {
        guard state == .idle else { return }
        startFailure = onFailure
        state = .starting
        if webView == nil { return fail("The mic isn't set up yet. Try again.") }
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
        if state != .idle { run("hushCancel()") }
        pendingStart = false
        state = .idle
        finishContinuation?.resume(returning: .failure(.init(message: Self.canceled)))
        finishContinuation = nil
    }

    private func run(_ script: String) {
        webView?.evaluateJavaScript(script, completionHandler: nil)
    }

    private func fail(_ text: String) {
        let wasStarting = state == .starting
        state = .idle
        pendingStart = false
        if wasStarting { startFailure?(text) }
        finishContinuation?.resume(returning: .failure(.init(message: text)))
        finishContinuation = nil
    }

    /// After a failure, start the next recording from a fresh web view.
    private func replaceWebView() {
        guard let view = webView?.superview else { return }
        tearDown()
        prepare(in: view)
    }

    fileprivate func receive(_ body: Any) {
        guard let message = body as? [String: Any], let type = message["type"] as? String else { return }
        switch type {
        case "started":
            state = .recording
        case "audio":
            let data = (message["data"] as? String).flatMap { Data(base64Encoded: $0) } ?? Data()
            if data.isEmpty {
                fail("No audio (\(message["detail"] as? String ?? "?"))")
                replaceWebView()
                return
            }
            state = .idle
            finishContinuation?.resume(returning: .success(data))
            finishContinuation = nil
        case "error":
            fail(message["message"] as? String ?? "Unknown error")
            replaceWebView()
        default:
            break
        }
    }

    private static let page = """
    <!doctype html><html><body><script>
    let rec = null, stream = null, chunks = [], canceled = false, events = [];
    const post = (m) => window.webkit.messageHandlers.hush.postMessage(m);
    async function hushStart() {
      try {
        canceled = false;
        events = [];
        stream = await navigator.mediaDevices.getUserMedia({ audio: { channelCount: 1, echoCancellation: false, noiseSuppression: false, autoGainControl: true } });
        const track = stream.getAudioTracks()[0];
        if (!track || track.readyState !== 'live' || track.muted) {
          stream.getTracks().forEach((t) => t.stop());
          post({ type: 'error', message: 'Mic stream not live (' + (track ? track.readyState + (track.muted ? ', muted' : '') : 'no track') + ')' });
          return;
        }
        track.onmute = () => events.push('mute');
        track.onunmute = () => events.push('unmute');
        track.onended = () => events.push('ended');
        const type = MediaRecorder.isTypeSupported('audio/mp4') ? 'audio/mp4' : '';
        rec = new MediaRecorder(stream, type ? { mimeType: type, audioBitsPerSecond: 64000 } : undefined);
        chunks = [];
        rec.ondataavailable = (e) => { if (e.data && e.data.size) chunks.push(e.data); };
        rec.onstop = async () => {
          stream.getTracks().forEach((t) => t.stop());
          if (canceled) return;
          const bytes = new Uint8Array(await new Blob(chunks, { type: rec.mimeType }).arrayBuffer());
          const detail = 'chunks ' + chunks.length + (events.length ? ', ' + events.join(' ') : '');
          let s = '';
          for (let i = 0; i < bytes.length; i += 0x8000) s += String.fromCharCode.apply(null, bytes.subarray(i, i + 0x8000));
          post({ type: 'audio', mime: rec.mimeType, data: btoa(s), detail: detail });
        };
        rec.onerror = (e) => post({ type: 'error', message: 'Recorder error: ' + (e.error ? e.error.name : 'unknown') });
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

    /// iOS can kill WebKit's process while the keyboard is in the background; start over with a new one.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard webView === self.webView else { return }
        fail("The mic stopped. Try again.")
        replaceWebView()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard webView === self.webView else { return }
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
