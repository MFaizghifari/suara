import Foundation

/// Cloud calls: Whisper transcription (Groq/OpenAI), structurize LLM, and
/// vision screen-assist with gemini -> groq -> openai fallback.
enum API {
    private static func makeSession() -> URLSession {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 60
        return URLSession(configuration: cfg)
    }

    private static var _session = makeSession()
    private static var lastUse = Date.distantPast
    private static let sessionLock = NSLock()

    /// Pooled connections die silently after ~90s idle; reaching for one
    /// costs a failed attempt plus retries (measured: up to 6.8s). Past a
    /// minute of quiet, start fresh instead — a new handshake is ~0.2s and
    /// happens during prewarm, while the user is still speaking.
    static var session: URLSession {
        sessionLock.lock()
        defer {
            lastUse = Date()
            sessionLock.unlock()
        }
        if Date().timeIntervalSince(lastUse) > 60 {
            _session.finishTasksAndInvalidate()
            _session = makeSession()
            NSLog("suara: connection was idle — opened a fresh one")
        }
        return _session
    }

    static let groqBase = "https://api.groq.com/openai/v1"
    static let geminiBase = "https://generativelanguage.googleapis.com/v1beta/openai"

    // MARK: - plumbing

    static func prewarm(base: String, key: String) {
        guard !key.isEmpty, let url = URL(string: "\(base)/models") else { return }
        var req = URLRequest(url: url)
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        session.dataTask(with: req).resume()
    }

    private static func postOnce(_ request: URLRequest) throws -> Data {
        let semaphore = DispatchSemaphore(value: 0)
        var result: Result<Data, Error> = .failure(
            NSError(domain: "Suara", code: 2, userInfo: [NSLocalizedDescriptionKey: "no response"]))
        session.dataTask(with: request) { data, response, error in
            if let error {
                result = .failure(error)
            } else if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
                let body = String(data: data ?? Data(), encoding: .utf8) ?? ""
                result = .failure(
                    NSError(
                        domain: "Suara", code: http.statusCode,
                        userInfo: [
                            NSLocalizedDescriptionKey:
                                "HTTP \(http.statusCode): \(String(body.prefix(300)))"
                        ]))
            } else {
                result = .success(data ?? Data())
            }
            semaphore.signal()
        }.resume()
        semaphore.wait()
        return try result.get()
    }

    private static func postSync(_ request: URLRequest) throws -> Data {
        // Keep-alive connections silently die after ~90s idle (URLError -1005
        // "network connection was lost") — retry transparently on transport
        // errors. HTTP errors don't retry.
        var lastError: Error?
        for attempt in 0..<3 {
            do {
                return try postOnce(request)
            } catch let error as URLError {
                lastError = error
                NSLog("suara: transport error (attempt \(attempt + 1)): \(error.code.rawValue)")
            } catch {
                throw error
            }
        }
        throw lastError ?? NSError(domain: "Suara", code: 2)
    }

    private static func chat(
        base: String, key: String, model: String, body extra: [String: Any],
        messages: [[String: Any]]
    ) throws -> String {
        guard let url = URL(string: "\(base)/chat/completions") else {
            throw NSError(domain: "Suara", code: 3)
        }
        var payload: [String: Any] = ["model": model, "messages": messages]
        for (k, v) in extra { payload[k] = v }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let data = try postSync(req)
        guard
            let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
            let choices = json["choices"] as? [[String: Any]],
            let message = choices.first?["message"] as? [String: Any],
            let content = message["content"] as? String
        else {
            throw NSError(
                domain: "Suara", code: 4,
                userInfo: [NSLocalizedDescriptionKey: "unexpected chat response"])
        }
        return content.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - transcription

    static func wavData(_ samples: [Float]) -> Data {
        var pcm = Data(capacity: samples.count * 2)
        for s in samples {
            var v = Int16(max(-1, min(1, s)) * 32767).littleEndian
            withUnsafeBytes(of: &v) { pcm.append(contentsOf: $0) }
        }
        var data = Data()
        func append32(_ v: UInt32) {
            var v = v.littleEndian
            withUnsafeBytes(of: &v) { data.append(contentsOf: $0) }
        }
        func append16(_ v: UInt16) {
            var v = v.littleEndian
            withUnsafeBytes(of: &v) { data.append(contentsOf: $0) }
        }
        data.append(Data("RIFF".utf8))
        append32(UInt32(36 + pcm.count))
        data.append(Data("WAVEfmt ".utf8))
        append32(16)
        append16(1)  // PCM
        append16(1)  // mono
        append32(16000)
        append32(16000 * 2)
        append16(2)
        append16(16)
        data.append(Data("data".utf8))
        append32(UInt32(pcm.count))
        data.append(pcm)
        return data
    }

    private static func transcribeOnce(
        _ samples: [Float], base: String, key: String, model: String, prompt: String,
        language: String?, verbose: Bool
    ) throws -> (text: String, logprob: Double) {
        guard let url = URL(string: "\(base)/audio/transcriptions") else {
            throw NSError(domain: "Suara", code: 3)
        }
        let boundary = "suara-\(UUID().uuidString)"
        var body = Data()
        func field(_ name: String, _ value: String) {
            body.append(Data("--\(boundary)\r\n".utf8))
            body.append(
                Data("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8))
        }
        field("model", model)
        if !prompt.isEmpty { field("prompt", prompt) }
        if let language { field("language", language) }
        if verbose { field("response_format", "verbose_json") }
        body.append(Data("--\(boundary)\r\n".utf8))
        body.append(
            Data(
                "Content-Disposition: form-data; name=\"file\"; filename=\"audio.wav\"\r\nContent-Type: audio/wav\r\n\r\n"
                    .utf8))
        body.append(wavData(samples))
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        req.setValue(
            "multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.httpBody = body

        let data = try postSync(req)
        guard
            let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
            let text = json["text"] as? String
        else {
            throw NSError(
                domain: "Suara", code: 4,
                userInfo: [NSLocalizedDescriptionKey: "unexpected transcription response"])
        }
        var logprob = -99.0
        if let segments = json["segments"] as? [[String: Any]], !segments.isEmpty {
            let values = segments.compactMap { $0["avg_logprob"] as? Double }
            if !values.isEmpty { logprob = values.reduce(0, +) / Double(values.count) }
        }
        return (text.trimmingCharacters(in: .whitespacesAndNewlines), logprob)
    }

    /// Whisper transcription via the configured cloud backend.
    ///
    /// In auto-language mode on Groq, decodes with EN and ID forced (in
    /// parallel) and keeps the higher-confidence result — Whisper's own
    /// detector routinely mislabels short accented English as Indonesian and
    /// then TRANSLATES it ("I'm trying this model" → "saya cuba model ini").
    static func transcribe(
        _ samples: [Float], config: Config, record: Bool = true, fast: Bool = false
    ) throws -> String {
        guard samples.count >= 16000 / 3 else { return "" }
        var sum: Float = 0
        for v in samples { sum += v * v }
        guard (sum / Float(samples.count)).squareRoot() >= 0.003 else { return "" }

        let backend = config.string("backend")
        let base: String
        let key: String
        let model: String
        let provider: String
        if backend == "openai", !config.string("openai_api_key").isEmpty {
            provider = "openai"
            base = "https://api.openai.com/v1"
            key = config.string("openai_api_key")
            model = config.string("openai_model")
        } else {
            provider = "groq"
            base = groqBase
            key = config.string("groq_api_key")
            model = config.string("groq_model")
        }
        let prompt = config.string("prompt")
        let language = config.string("language")

        let text: String
        let dualDecode =
            !fast && provider == "groq" && (language == "auto" || language.isEmpty)
            && config.bool("smart_language", default: true)
        if dualDecode {
            var results: [String: (text: String, logprob: Double)] = [:]
            let lock = NSLock()
            let group = DispatchGroup()
            for lang in ["en", "id"] {
                group.enter()
                DispatchQueue.global().async {
                    defer { group.leave() }
                    if let r = try? transcribeOnce(
                        samples, base: base, key: key, model: model, prompt: prompt,
                        language: lang, verbose: true)
                    {
                        lock.lock()
                        results[lang] = r
                        lock.unlock()
                    }
                }
            }
            group.wait()
            let en = results["en"]
            let id = results["id"]
            if en == nil, id == nil {
                // both forced decodes failed — final attempt with auto-detect
                text = try transcribeOnce(
                    samples, base: base, key: key, model: model, prompt: prompt,
                    language: nil, verbose: false
                ).text
            } else {
                let winner = (en?.logprob ?? -1e9) >= (id?.logprob ?? -1e9) ? en! : id!
                NSLog(
                    "suara: dual-decode en=%.3f id=%.3f → %@",
                    en?.logprob ?? -99, id?.logprob ?? -99,
                    winner.text == (en?.text ?? "") ? "en" : "id")
                text = winner.text
            }
        } else {
            text = try transcribeOnce(
                samples, base: base, key: key, model: model, prompt: prompt,
                language: (language == "auto" || language.isEmpty) ? nil : language,
                verbose: false
            ).text
        }

        if record { Usage.record(provider, config: config) }
        return TextCleanup.finish(text, config: config)
    }

    // MARK: - structurize skill

    private static let structurePrompt = """
        You clean up dictated speech into well-structured written text.
        Rules:
        - NEVER translate. Every word stays in the language it was spoken in. If the speaker code-switches mid-sentence (e.g. Indonesian mixed with English), the output keeps the exact same mix.
        - Never add information, never drop information, never change meaning.
        - Remove filler words, false starts, and repetitions (eee, anu, kayak, ya, you know, hmm).
        - If the content enumerates two or more items or steps, ALWAYS format them as a bullet list ('- '), one item per bullet, with a short lead-in line. Otherwise use clean sentences and short paragraphs.
        - Fix punctuation and capitalization.
        - Output ONLY the cleaned text. No commentary, no quotes around it.
        """

    static func structurize(_ text: String, config: Config) -> String {
        let key = config.string("groq_api_key")
        guard !key.isEmpty else { return text }
        let messages: [[String: Any]] = [
            ["role": "system", "content": structurePrompt],
            ["role": "user", "content": text],
        ]
        do {
            let out = try chat(
                base: groqBase, key: key, model: config.string("format_model"),
                body: ["temperature": 0], messages: messages)
            Usage.record("groq", config: config)
            return out.isEmpty ? text : out
        } catch {
            NSLog("suara: structurize failed, pasting raw: \(error.localizedDescription)")
            return text
        }
    }

    // MARK: - screen assist skill

    private static let screenPrompt = """
        You are a screen assistant. The attached image is a screenshot of the window the user is looking at — often a chat, email, or document. Follow the user's instruction about it.
        Rules:
        - First read the screen carefully: who the participants are, what was said or written, and especially the most recent messages or the main content. Ground your answer in those specifics — never be generic.
        - Reply in the same language as the instruction (Indonesian stays Indonesian, English stays English, mixed stays mixed).
        - Match the depth the instruction calls for: a summary should capture all key points; a drafted reply should address everything that needs answering, in a natural human tone as if the user wrote it.
        - Output PLAIN TEXT only — NO markdown formatting of any kind: no asterisks for bold/italic, no #, no backticks, no code fences. For a list, use a dash and a space.
        - Output ONLY the requested text, ready to paste where the user's cursor is — no preamble, no explanations about what you see.

        Instruction:
        """

    static func answerAboutScreen(instruction: String, jpeg: Data, config: Config) throws
        -> String
    {
        let b64 = jpeg.base64EncodedString()
        let messages: [[String: Any]] = [
            [
                "role": "user",
                "content": [
                    ["type": "text", "text": screenPrompt + instruction],
                    [
                        "type": "image_url",
                        "image_url": ["url": "data:image/jpeg;base64,\(b64)"],
                    ],
                ],
            ]
        ]

        var providers: [(String, String, String, String, [String: Any])] = []
        if !config.string("gemini_api_key").isEmpty {
            providers.append(
                (
                    "gemini", geminiBase, config.string("gemini_api_key"),
                    config.string("gemini_vision_model"),
                    ["temperature": 0.3, "reasoning_effort": "none"]
                ))
        }
        if !config.string("groq_api_key").isEmpty {
            providers.append(
                (
                    "groq", groqBase, config.string("groq_api_key"),
                    config.string("vision_model"), ["temperature": 0.3]
                ))
        }
        if !config.string("openai_api_key").isEmpty {
            providers.append(
                (
                    "openai", "https://api.openai.com/v1", config.string("openai_api_key"),
                    "gpt-4o-mini", ["temperature": 0.3]
                ))
        }

        var lastError: Error = NSError(
            domain: "Suara", code: 5,
            userInfo: [NSLocalizedDescriptionKey: "no API key for screen assistant"])
        for (name, base, key, model, extra) in providers {
            do {
                let out = try chat(
                    base: base, key: key, model: model, body: extra, messages: messages)
                Usage.record(name, config: config)
                return TextCleanup.stripMarkdown(out)
            } catch {
                NSLog("suara: vision provider failed, trying next: \(error.localizedDescription)")
                lastError = error
            }
        }
        throw lastError
    }
}
