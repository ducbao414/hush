import Foundation
import Testing
@testable import Hush

@Suite struct CleanupServiceTests {
    @Test func lightPromptOmitsVocabularyWhenEmpty() {
        let prompt = CleanupService.systemPrompt(mode: .light, vocabulary: [" ", ""], hasAudio: false)
        #expect(prompt.contains("dictation cleanup engine"))
        #expect(!prompt.contains("Spell these terms"))
        #expect(!prompt.contains("tighten wordy phrasing"))
    }

    @Test func polishedPromptAddsTighteningAndVocabulary() {
        let prompt = CleanupService.systemPrompt(mode: .polished, vocabulary: ["Hush", "SwiftData", "Hush", "  Gemini  "], hasAudio: true)
        #expect(prompt.contains("tighten wordy phrasing"))
        #expect(prompt.contains("Hush, SwiftData, Gemini"))
    }

    @Test func requestHasExpectedShape() throws {
        let request = try CleanupService.makeRequest(
            draft: "hello world", mode: .light, vocabulary: [],
            apiKey: "KEY", model: "gemini-3.5-flash-lite", timeout: 8
        )
        #expect(request.url?.absoluteString == "https://generativelanguage.googleapis.com/v1beta/models/gemini-3.5-flash-lite:generateContent")
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "x-goog-api-key") == "KEY")
        #expect(request.timeoutInterval == 8)
        #expect(request.url?.query == nil) // key must not leak into the URL

        let httpBody = try #require(request.httpBody)
        let json = try #require(try JSONSerialization.jsonObject(with: httpBody) as? [String: Any])
        let system = try #require(json["system_instruction"] as? [String: Any])
        #expect(system["role"] == nil)
        let contents = try #require(json["contents"] as? [[String: Any]])
        #expect(contents.first?["role"] as? String == "user")
        let text = try #require((contents.first?["parts"] as? [[String: Any]])?.first?["text"] as? String)
        #expect(text.contains("hello world"))
        let config = try #require(json["generationConfig"] as? [String: Any])
        #expect(config["temperature"] as? Double == 0.2)
        #expect(config["maxOutputTokens"] as? Int == 2048)
    }

    @Test func emptyModelFallsBackToDefault() throws {
        let request = try CleanupService.makeRequest(draft: "x", mode: .light, vocabulary: [], apiKey: "k", model: "  ", timeout: 8)
        #expect(request.url?.path().contains(CleanupService.defaultModel) == true)
    }

    @Test func audioRequestSendsInlineAudioAndDraft() throws {
        let audio = EncodedAudio(data: Data([1, 2, 3]), mimeType: "audio/aac")
        let request = try CleanupService.makeRequest(
            draft: "the Cuban Eats pod", audio: audio, mode: .light, vocabulary: ["Kubernetes"],
            apiKey: "k", model: "m", timeout: 8
        )
        let body = try #require(request.httpBody)
        let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        let parts = try #require((json["contents"] as? [[String: Any]])?.first?["parts"] as? [[String: Any]])
        #expect(parts.count == 2)
        let inline = try #require(parts[0]["inline_data"] as? [String: String])
        #expect(inline["mime_type"] == "audio/aac")
        #expect(inline["data"] == Data([1, 2, 3]).base64EncodedString())
        #expect(parts[0]["text"] == nil) // nil fields are omitted, not sent as null
        #expect((parts[1]["text"] as? String)?.contains("<draft_transcript>\nthe Cuban Eats pod") == true)
        let system = try #require(((json["system_instruction"] as? [String: Any])?["parts"] as? [[String: Any]])?.first?["text"] as? String)
        #expect(system.contains("AUDIO is the source of truth"))
        #expect(system.contains("Kubernetes"))
    }

    @Test func parsesAndConcatenatesTextParts() throws {
        let body = """
        {"candidates":[{"content":{"role":"model","parts":[{"text":"Hello, "},{"text":"world."}]},"finishReason":"STOP"}]}
        """
        #expect(try CleanupService.parse(data: Data(body.utf8), statusCode: 200, model: "m") == "Hello, world.")
    }

    @Test func skipsThoughtParts() throws {
        let body = """
        {"candidates":[{"content":{"parts":[{"text":"thinking...","thought":true},{"text":"Final."}]}}]}
        """
        #expect(try CleanupService.parse(data: Data(body.utf8), statusCode: 200, model: "m") == "Final.")
    }

    @Test func stripsEchoedTagsAndQuotes() {
        #expect(CleanupService.stripWrapping("<transcript>\nHi there.\n</transcript>") == "Hi there.")
        #expect(CleanupService.stripWrapping("<draft_transcript>Hi there.</draft_transcript>") == "Hi there.")
        #expect(CleanupService.stripWrapping("\"Hi there.\"") == "Hi there.")
        #expect(CleanupService.stripWrapping("He said \"hi\" and \"bye\"") == "He said \"hi\" and \"bye\"")
    }

    @Test func mapsInvalidKey() {
        let body = """
        {"error":{"code":400,"message":"API key not valid. Please pass a valid API key.","status":"INVALID_ARGUMENT","details":[{"@type":"type.googleapis.com/google.rpc.ErrorInfo","reason":"API_KEY_INVALID"}]}}
        """
        #expect(throws: CleanupError.invalidAPIKey) {
            try CleanupService.parse(data: Data(body.utf8), statusCode: 400, model: "m")
        }
        #expect(CleanupError.invalidAPIKey.pointsToSettings)
    }

    @Test func mapsModelNotFoundAndRateLimit() {
        #expect(throws: CleanupError.modelNotFound("nope")) {
            try CleanupService.parse(data: Data("{\"error\":{\"code\":404,\"message\":\"not found\"}}".utf8), statusCode: 404, model: "nope")
        }
        #expect(throws: CleanupError.rateLimited) {
            try CleanupService.parse(data: Data("{}".utf8), statusCode: 429, model: "m")
        }
    }

    @Test func blockedPrompt() {
        #expect(throws: CleanupError.blocked("SAFETY")) {
            try CleanupService.parse(data: Data("{\"promptFeedback\":{\"blockReason\":\"SAFETY\"}}".utf8), statusCode: 200, model: "m")
        }
    }

    @Test func offModeAndEmptyInputSkipNetwork() async throws {
        // An empty key would throw if a request were attempted.
        let service = CleanupService(apiKey: "", model: "m", vocabulary: [])
        #expect(try await service.clean("  hi  ", mode: .off) == "hi")
        #expect(try await service.clean("   \n ", mode: .light) == "")
        await #expect(throws: CleanupError.missingAPIKey) {
            try await service.clean("hello", mode: .light)
        }
    }
}

@Suite struct KeyboardBridgeTests {
    private func scratchDefaults() -> UserDefaults {
        let name = "hush-tests-\(UUID().uuidString)"
        return UserDefaults(suiteName: name)!
    }

    @Test func stateRoundTripsAndHeartbeatExpires() {
        let defaults = scratchDefaults()
        #expect(!KeyboardBridge.readState(from: defaults).isSessionAlive()) // nothing written yet
        let now = Date()
        KeyboardBridge.writeState(.init(phase: .transcribing, heartbeat: now, message: "Hi", messageAt: now), to: defaults)
        let state = KeyboardBridge.readState(from: defaults)
        #expect(state.phase == .transcribing)
        #expect(state.isSessionAlive(now: now.addingTimeInterval(3)))
        #expect(!state.isSessionAlive(now: now.addingTimeInterval(KeyboardBridge.heartbeatTimeout + 1)))
        #expect(state.recentMessage(now: now.addingTimeInterval(2)) == "Hi")
        #expect(state.recentMessage(now: now.addingTimeInterval(10)) == nil)
    }

    @Test func resultIsDeliveredOnceAndExpires() {
        let defaults = scratchDefaults()
        let result = KeyboardBridge.Result(text: "Hello there.")
        KeyboardBridge.writeResult(result, to: defaults)
        var read = KeyboardBridge.readResult(from: defaults)
        #expect(read?.text == "Hello there.")
        #expect(read?.isDeliverable() == true)
        #expect(read?.isDeliverable(now: .now.addingTimeInterval(KeyboardBridge.resultMaxAge + 1)) == false)
        read?.consumed = true
        KeyboardBridge.writeResult(read!, to: defaults)
        #expect(KeyboardBridge.readResult(from: defaults)?.isDeliverable() == false)
    }

    @MainActor @Test func urlInboxHandlesKeyboardURLs() {
        let inbox = URLInbox()
        #expect(inbox.handle(KeyboardBridge.sessionURL))
        #expect(inbox.take() == .session)
        #expect(inbox.take() == nil)
        #expect(inbox.handle(KeyboardBridge.setupURL))
        #expect(inbox.take() == .setup)
        #expect(!inbox.handle(URL(string: "hush://start")!)) // in-app dictation is gone
        #expect(!inbox.handle(URL(string: "https://session")!))
    }

    @Test func notificationsAreDistinct() {
        let names: Set = [KeyboardBridge.transcribeNotification, KeyboardBridge.stateNotification, KeyboardBridge.fullAccessNotification]
        #expect(names.count == 3)
    }

    @Test func loadsKeyboardRecordingAs16kMono() throws {
        // The keyboard sends Safari's MediaRecorder output (AAC in MP4); the app decodes it for Parakeet.
        let tone = RecordedAudio(samples: (0..<48_000).map { Float(sin(Double($0) * 0.2) * 0.3) })
        let url = URL.temporaryDirectory.appending(path: "capture-\(UUID()).m4a")
        try AudioEncoder.aac(tone).data.write(to: url)
        let audio = try AudioFileLoader.load(url)
        #expect(abs(audio.duration - 3) < 0.2)
        #expect(!audio.isEffectivelyEmpty)
    }

    @Test func fullAccessFlag() {
        let defaults = scratchDefaults()
        #expect(!KeyboardBridge.keyboardSeenWithFullAccess(in: defaults))
        KeyboardBridge.markKeyboardSeenWithFullAccess(in: defaults)
        #expect(KeyboardBridge.keyboardSeenWithFullAccess(in: defaults))
    }
}
