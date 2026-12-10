import Foundation
import llama

/// What to predict for the text before the cursor: the next word, or the rest of the word being typed.
struct PredictionQuery: Equatable, Sendable {
    /// The text the model continues (the partial word and trailing spaces removed).
    var context: String
    /// The letters typed so far of the current word; empty for a next-word prediction.
    var prefix: String
    /// The word follows a space, so its first token carries a leading space (not at the start of a line).
    var spaceBefore: Bool

    /// How much text is tokenized. The model sees at most `WordPredictor.maxPromptTokens` of it, but
    /// a longer tail lets the predictor keep its window's start fixed while the text grows.
    static let maxContextCharacters = 1000

    /// Nil when nothing sensible can be predicted (e.g. right after "foo." or inside "a.b").
    static func parse(_ text: String) -> PredictionQuery? {
        var prefix = ""
        for ch in text.reversed() {
            guard ch.isLetter || ch == "'" || ch == "’" else { break }
            prefix.insert(ch, at: prefix.startIndex)
        }
        while let first = prefix.first, first == "'" || first == "’" { prefix.removeFirst() }
        var rest = String(text.dropLast(prefix.count))
        if let last = rest.last {
            if prefix.isEmpty {
                // A next word comes after a space or a new line, not right after "word" or ",".
                guard last.isWhitespace else { return nil }
            } else {
                guard last.isWhitespace || "([{\"“‘".contains(last) else { return nil }
            }
        }
        while let last = rest.last, last == " " || last == "\t" { rest.removeLast() }
        let spaceBefore = !(rest.isEmpty || rest.last?.isNewline == true || "([{\"“‘".contains(rest.last!))
        if rest.count > maxContextCharacters {
            // Start at a word boundary so the model doesn't see half a word.
            var tail = rest.suffix(maxContextCharacters)
            if let space = tail.firstIndex(where: \.isWhitespace) { tail = tail[tail.index(after: space)...] }
            rest = String(tail)
        }
        return PredictionQuery(context: rest, prefix: prefix, spaceBefore: spaceBefore)
    }
}

enum PredictorLoadError: LocalizedError {
    case model, context, simulator
    var errorDescription: String? {
        switch self {
        case .model: "Couldn't load the prediction model."
        case .context: "Couldn't set up the prediction model."
        case .simulator: "Predictive text doesn't run in the Simulator."
        }
    }
}

#if targetEnvironment(simulator)
/// llama.cpp has no Simulator build (`scripts/setup-llama.sh` links an empty stub), so no predictions here.
actor WordPredictor {
    init(modelURL: URL) throws { throw PredictorLoadError.simulator }
    func predict(_ query: PredictionQuery, count: Int = 3) -> [String] { [] }
}
#else
/// Next-word prediction with a small language model (SmolLM2 360M) through llama.cpp, on the CPU only:
/// iOS doesn't let background apps use the GPU, and Hush is in the background while the keyboard types.
///
/// The model file is memory-mapped and weight repacking is off, so the weights stay file-backed (iOS can
/// page them out) instead of counting against Hush's memory; what counts is the small context cache.
actor WordPredictor {
    // Only touched on the actor (and in deinit, when nothing else can).
    private nonisolated(unsafe) let model: OpaquePointer
    private nonisolated(unsafe) let context: OpaquePointer
    private nonisolated(unsafe) let vocab: OpaquePointer
    private nonisolated(unsafe) let batch: OpaquePointer
    /// Each token's text, decoded once.
    private let pieces: [String]
    private let bos: llama_token?
    /// Tokens currently in the context cache, so the next request only evaluates what changed.
    private var cached: [llama_token] = []

    private static let contextTokens: UInt32 = 256
    /// Leaves room in the context for extending candidate words.
    private static let maxPromptTokens = 192
    /// When the window fills up it restarts this long, so it can grow again before the next restart.
    private static let freshPromptTokens = 96
    /// How many leading tokens identify where the cached window starts in new text.
    private static let anchorTokens = 8

    init(modelURL: URL) throws {
        Self.initializeBackend
        var modelParams = llama_model_default_params()
        modelParams.n_gpu_layers = 0
        modelParams.use_extra_bufts = false // no repacked (private, counted) copy of the weights
        var devices: [ggml_backend_dev_t?] = [ggml_backend_dev_by_type(GGML_BACKEND_DEVICE_TYPE_CPU), nil]
        let loaded = devices.withUnsafeMutableBufferPointer { buffer -> OpaquePointer? in
            modelParams.devices = buffer.baseAddress
            return llama_model_load_from_file(modelURL.path, modelParams)
        }
        guard let loaded else { throw PredictorLoadError.model }

        var contextParams = llama_context_default_params()
        contextParams.n_ctx = Self.contextTokens
        contextParams.n_batch = Self.contextTokens
        contextParams.n_ubatch = Self.contextTokens
        contextParams.n_seq_max = 1
        // Single-token steps on the performance cores; the first (longer) prompt can use more.
        contextParams.n_threads = 2
        contextParams.n_threads_batch = Int32(min(4, ProcessInfo.processInfo.activeProcessorCount))
        contextParams.offload_kqv = false
        contextParams.op_offload = false
        contextParams.no_perf = true
        guard let context = llama_init_from_model(loaded, contextParams),
              let batch = llama_batch_ext_init(context) else {
            llama_model_free(loaded)
            throw PredictorLoadError.context
        }
        let vocab = llama_model_get_vocab(loaded)!
        model = loaded
        self.context = context
        self.vocab = vocab
        self.batch = batch
        let bosToken = llama_vocab_bos(vocab)
        bos = bosToken >= 0 ? bosToken : nil
        pieces = (0..<llama_vocab_n_tokens(vocab)).map { Self.piece(vocab, $0) }
    }

    deinit {
        llama_batch_ext_free(batch)
        llama_free(context)
        llama_model_free(model)
    }

    /// Up to `count` words, most likely first. With a prefix, completions of it (keeping its letters).
    func predict(_ query: PredictionQuery, count: Int = 3) -> [String] {
        var prompt = window(tokenize(query.context))
        if prompt.isEmpty, let bos { prompt = [bos] }
        guard !prompt.isEmpty else { return [] }
        guard let logits = evaluate(prompt) else { return [] }

        let lead = query.spaceBefore ? " " : ""
        let typed = query.prefix.lowercased()
        // First tokens that can start the word, best first.
        var starts: [(token: llama_token, body: String, score: Float)] = []
        for (index, piece) in pieces.enumerated() where piece.hasPrefix(lead) {
            let body = String(piece.dropFirst(lead.count))
            guard let first = body.first, first.isLetter, Self.isWordText(body) else { continue }
            if !typed.isEmpty {
                let lower = body.lowercased()
                guard lower.hasPrefix(typed) || typed.hasPrefix(lower) else { continue }
            }
            starts.append((llama_token(index), body, logits[index]))
        }
        starts.sort { $0.score > $1.score }

        var words: [String] = []
        var seen: Set<String> = [typed]
        for start in starts.prefix(count * 3) {
            guard words.count < count else { break }
            guard let word = complete(start.token, body: start.body, prefix: typed, after: prompt) else { continue }
            // Keep the letters as the user typed them.
            let result = query.prefix.isEmpty ? word : query.prefix + word.dropFirst(query.prefix.count)
            if seen.insert(result.lowercased()).inserted { words.append(result) }
        }
        return words
    }

    // MARK: - Words

    /// Extends a word's first token until the word ends (the most likely next token starts a new word),
    /// matching whatever is left of the typed prefix. Nil if the prefix can't be matched.
    private func complete(_ token: llama_token, body: String, prefix: String, after prompt: [llama_token]) -> String? {
        defer { rewind(to: prompt.count) }
        var word = body
        var position = prompt.count
        var next = token
        for _ in 0..<4 {
            guard let logits = step(next, at: position) else { return nil }
            position += 1
            let remaining = prefix.count > word.count ? String(prefix.dropFirst(word.count)) : ""
            let best: Int?
            if remaining.isEmpty {
                let top = argmax(logits)
                // A continuation has no leading space and is part of a word ("s", "'t", "ing").
                best = Self.isContinuation(pieces[top]) ? top : nil
            } else {
                best = bestContinuation(logits, matching: remaining)
                if best == nil { return nil }
            }
            guard let best else { return word }
            word += pieces[best]
            next = llama_token(best)
        }
        return prefix.count > word.count ? nil : word
    }

    private func bestContinuation(_ logits: UnsafePointer<Float>, matching remaining: String) -> Int? {
        var best: (index: Int, score: Float)?
        for (index, piece) in pieces.enumerated() where Self.isContinuation(piece) {
            let lower = piece.lowercased()
            guard lower.hasPrefix(remaining) || remaining.hasPrefix(lower) else { continue }
            if best == nil || logits[index] > best!.score { best = (index, logits[index]) }
        }
        return best?.index
    }

    private static func isWordText(_ text: String) -> Bool {
        text.allSatisfy { $0.isLetter || $0 == "'" || $0 == "’" }
    }

    private static func isContinuation(_ piece: String) -> Bool {
        guard let first = piece.first, first.isLetter || first == "'" || first == "’" else { return false }
        return isWordText(piece)
    }

    private func argmax(_ logits: UnsafePointer<Float>) -> Int {
        var best = 0
        var bestScore = -Float.infinity
        for index in 0..<pieces.count where logits[index] > bestScore {
            best = index
            bestScore = logits[index]
        }
        return best
    }

    // MARK: - Window

    /// The part of the text the model sees. Cached work is reused only while the prompt starts the same,
    /// and the incoming text's start slides once it's long, so a plain "last N tokens" would re-evaluate
    /// the whole prompt on every keystroke. Instead the window keeps its start (found again by its first
    /// tokens) until it's full, then restarts shorter: one full evaluation every ~100 tokens typed.
    private func window(_ tokens: [llama_token]) -> [llama_token] {
        if cached.count >= Self.anchorTokens,
           let start = Self.firstIndex(of: cached.prefix(Self.anchorTokens), in: tokens),
           tokens.count - start <= Self.maxPromptTokens {
            return Array(tokens[start...])
        }
        return tokens.count <= Self.maxPromptTokens ? tokens : Array(tokens.suffix(Self.freshPromptTokens))
    }

    private static func firstIndex(of needle: ArraySlice<llama_token>, in tokens: [llama_token]) -> Int? {
        guard tokens.count >= needle.count else { return nil }
        return (0...(tokens.count - needle.count)).first { tokens[$0..<($0 + needle.count)].elementsEqual(needle) }
    }

    // MARK: - llama.cpp

    /// Evaluates the prompt, reusing the cached prefix; returns the next-token logits (copied, since the
    /// word extensions that follow overwrite them).
    private func evaluate(_ prompt: [llama_token]) -> [Float]? {
        var common = zip(cached, prompt).prefix { $0 == $1 }.count
        if common == prompt.count { common -= 1 } // re-run the last token to get its logits
        rewind(to: common)
        llama_batch_ext_clear(batch)
        for position in common..<prompt.count {
            let index = llama_batch_ext_add_token(batch, 0, prompt[position])
            guard index >= 0 else { return nil }
            var pos = llama_pos(position)
            llama_batch_ext_set_pos(batch, index, &pos)
            llama_batch_ext_set_output_logits(batch, index, position == prompt.count - 1)
        }
        guard llama_process(context, LLAMA_PROCESS_TYPE_DECODE, batch) == 0,
              let logits = llama_get_logits_ith(context, -1) else {
            cached = []
            llama_memory_seq_rm(llama_get_memory(context), -1, -1, -1)
            return nil
        }
        cached = prompt
        return Array(UnsafeBufferPointer(start: logits, count: pieces.count))
    }

    /// Feeds one token at `position`; returns the logits for the token after it.
    private func step(_ token: llama_token, at position: Int) -> UnsafePointer<Float>? {
        llama_batch_ext_clear(batch)
        let index = llama_batch_ext_add_token(batch, 0, token)
        guard index >= 0 else { return nil }
        var pos = llama_pos(position)
        llama_batch_ext_set_pos(batch, index, &pos)
        llama_batch_ext_set_output_logits(batch, index, true)
        guard llama_process(context, LLAMA_PROCESS_TYPE_DECODE, batch) == 0 else { return nil }
        return UnsafePointer(llama_get_logits_ith(context, -1))
    }

    /// Drops cached tokens from `count` on.
    private func rewind(to count: Int) {
        llama_memory_seq_rm(llama_get_memory(context), 0, llama_pos(count), -1)
        if cached.count > count { cached.removeLast(cached.count - count) }
    }

    private func tokenize(_ text: String) -> [llama_token] {
        guard !text.isEmpty else { return [] }
        let utf8 = Array(text.utf8CString.dropLast()) // without the NUL
        var tokens = [llama_token](repeating: 0, count: utf8.count + 2)
        let count = utf8.withUnsafeBufferPointer { chars in
            llama_tokenize(vocab, chars.baseAddress, Int32(chars.count), &tokens, Int32(tokens.count), false, false)
        }
        return count > 0 ? Array(tokens.prefix(Int(count))) : []
    }

    private static func piece(_ vocab: OpaquePointer, _ token: llama_token) -> String {
        var buffer = [CChar](repeating: 0, count: 64)
        let length = llama_token_to_piece(vocab, token, &buffer, Int32(buffer.count), 0, false)
        guard length > 0 else { return "" }
        let bytes = buffer.prefix(Int(length)).map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self)
    }

    private static let initializeBackend: Void = {
        llama_log_set({ _, _, _ in }, nil) // llama.cpp is chatty on stderr
        llama_backend_init()
    }()
}
#endif
