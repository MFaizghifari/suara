import AppKit

final class SpeculativeAnswer {
    let instruction: String
    var result: String?
    let done = DispatchSemaphore(value: 0)
    init(instruction: String) { self.instruction = instruction }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let config = Config()
    let recorder = Recorder()
    lazy var overlay = Overlay(levelSource: { [weak self] in self?.recorder.level ?? 0 })

    var statusItem: NSStatusItem!
    var hotkey: Hotkey!
    var statusMenuItem: NSMenuItem!
    var lastItem: NSMenuItem!
    var usageItem: NSMenuItem!
    var engineItems: [String: NSMenuItem] = [:]
    var languageItems: [String: NSMenuItem] = [:]
    var hotkeyItems: [String: NSMenuItem] = [:]

    var structured = false
    var listenLabel = "Listening"
    var pausedMedia = false
    var screenshot: Data?
    var spec: SpeculativeAnswer?
    let jobs = DispatchQueue(label: "io.github.mfaizghifari.suara.jobs")
    var pendingJobs = 0
    let pendingLock = NSLock()

    func applicationDidFinishLaunching(_ notification: Notification) {
        System.requestPermissions()
        setupMenu()
        hotkey = Hotkey(
            mainKeyName: config.string("hotkey"),
            onPress: { [weak self] kind in self?.onHold(structured: kind == .structured) },
            onRelease: { [weak self] _ in self?.onRelease() })
        // Warm the audio engine: without this the FIRST dictation after
        // launch captures 0.0s no matter how long the key is held.
        DispatchQueue.global().async { [weak self] in
            guard let self else { return }
            try? self.recorder.start()
            Thread.sleep(forTimeInterval: 0.4)
            _ = self.recorder.stop()
            NSLog("suara: audio engine warmed")
        }
    }

    // MARK: menu bar

    func statusText() -> String {
        let main = Hotkey.labels[config.string("hotkey")] ?? "Right ⌥"
        return "Hold \(main) to talk · Right ⌘ (Command) to structure"
    }

    func setupMenu() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        setTitle("🎙")
        let menu = NSMenu()

        statusMenuItem = NSMenuItem(title: statusText(), action: nil, keyEquivalent: "")
        statusMenuItem.isEnabled = false
        menu.addItem(statusMenuItem)

        lastItem = NSMenuItem(title: "Last: —", action: nil, keyEquivalent: "")
        lastItem.isEnabled = false
        menu.addItem(lastItem)

        usageItem = NSMenuItem(
            title: Usage.summaryText(), action: #selector(openUsageDashboard),
            keyEquivalent: "")
        usageItem.target = self
        menu.addItem(usageItem)
        menu.addItem(.separator())

        // Skills
        let skills = NSMenu()
        for (key, title) in [
            ("structurize", "Structurize — tidy into bullets (Right ⌘)"),
            ("screen_assist", "Screen Assistant — start with “Layar, …”"),
        ] {
            let item = NSMenuItem(
                title: title, action: #selector(toggleSkill(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = key
            item.state = config.skill(key) ? .on : .off
            skills.addItem(item)
        }
        let skillsRoot = NSMenuItem(title: "Skills", action: nil, keyEquivalent: "")
        menu.addItem(skillsRoot)
        menu.setSubmenu(skills, for: skillsRoot)

        // Engine
        let engines = NSMenu()
        for (key, title) in [
            ("groq", "Groq whisper-large-v3-turbo (API key, fast)"),
            ("openai", "OpenAI gpt-4o-transcribe (API key)"),
        ] {
            let item = NSMenuItem(
                title: title, action: #selector(pickEngine(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = key
            item.state = config.string("backend") == key ? .on : .off
            engines.addItem(item)
            engineItems[key] = item
        }
        let engineRoot = NSMenuItem(title: "Engine", action: nil, keyEquivalent: "")
        menu.addItem(engineRoot)
        menu.setSubmenu(engines, for: engineRoot)

        // Language
        let languages = NSMenu()
        for (key, title) in [
            ("auto", "Auto-detect (EN + ID, campur boleh)"),
            ("en", "English only"),
            ("id", "Bahasa Indonesia only"),
        ] {
            let item = NSMenuItem(
                title: title, action: #selector(pickLanguage(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = key
            item.state = config.string("language") == key ? .on : .off
            languages.addItem(item)
            languageItems[key] = item
        }
        let languageRoot = NSMenuItem(title: "Language", action: nil, keyEquivalent: "")
        menu.addItem(languageRoot)
        menu.setSubmenu(languages, for: languageRoot)

        // Hotkey
        let hotkeys = NSMenu()
        for key in ["right_option", "left_option", "right_command", "right_shift", "f9", "f10"] {
            let item = NSMenuItem(
                title: Hotkey.labels[key]!, action: #selector(pickHotkey(_:)),
                keyEquivalent: "")
            item.target = self
            item.representedObject = key
            item.state = config.string("hotkey") == key ? .on : .off
            hotkeys.addItem(item)
            hotkeyItems[key] = item
        }
        let hotkeyRoot = NSMenuItem(title: "Hotkey", action: nil, keyEquivalent: "")
        menu.addItem(hotkeyRoot)
        menu.setSubmenu(hotkeys, for: hotkeyRoot)

        // Pause music
        let pauseItem = NSMenuItem(
            title: "Pause Music While Dictating", action: #selector(togglePauseMedia(_:)),
            keyEquivalent: "")
        pauseItem.target = self
        pauseItem.state = config.bool("pause_media", default: true) ? .on : .off
        menu.addItem(pauseItem)
        menu.addItem(.separator())

        // API keys
        for (field, label) in [
            ("openai_api_key", "Set OpenAI API Key…"),
            ("groq_api_key", "Set Groq API Key…"),
            ("gemini_api_key", "Set Gemini API Key…"),
        ] {
            let item = NSMenuItem(
                title: label, action: #selector(setAPIKey(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = field
            menu.addItem(item)
        }

        let openConfig = NSMenuItem(
            title: "Open Config File…", action: #selector(openConfigFile(_:)),
            keyEquivalent: "")
        openConfig.target = self
        menu.addItem(openConfig)
        menu.addItem(.separator())
        menu.addItem(
            NSMenuItem(
                title: "Quit Suara", action: #selector(NSApplication.terminate(_:)),
                keyEquivalent: "q"))

        statusItem.menu = menu
    }

    func setTitle(_ title: String) {
        DispatchQueue.main.async { self.statusItem.button?.title = title }
    }

    func refreshUsage() {
        DispatchQueue.main.async { self.usageItem.title = Usage.summaryText() }
    }

    // MARK: menu actions

    @objc func openUsageDashboard(_ sender: NSMenuItem) {
        NSWorkspace.shared.open(URL(string: "https://aistudio.google.com/app/usage")!)
    }

    @objc func toggleSkill(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        let next = !config.skill(key)
        config.setSkill(key, next)
        sender.state = next ? .on : .off
    }

    @objc func pickEngine(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        config.set("backend", key)
        for (name, item) in engineItems { item.state = name == key ? .on : .off }
    }

    @objc func pickLanguage(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        config.set("language", key)
        for (name, item) in languageItems { item.state = name == key ? .on : .off }
    }

    @objc func pickHotkey(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        guard key != config.string("structure_hotkey") else {
            let alert = NSAlert()
            alert.messageText = "Hotkey in use"
            alert.informativeText =
                "\(Hotkey.labels[key]!) is the structured-dictation key."
            alert.runModal()
            return
        }
        config.set("hotkey", key)
        hotkey.setMainKey(key)
        statusMenuItem.title = statusText()
        for (name, item) in hotkeyItems { item.state = name == key ? .on : .off }
    }

    @objc func togglePauseMedia(_ sender: NSMenuItem) {
        let next = !config.bool("pause_media", default: true)
        config.set("pause_media", next)
        sender.state = next ? .on : .off
    }

    @objc func setAPIKey(_ sender: NSMenuItem) {
        guard let field = sender.representedObject as? String else { return }
        let alert = NSAlert()
        alert.messageText = sender.title.replacingOccurrences(of: "…", with: "")
        alert.informativeText = "Paste your API key:"
        let input = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        input.stringValue = config.string(field)
        alert.accessoryView = input
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            config.set(field, input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    @objc func openConfigFile(_ sender: NSMenuItem) {
        NSWorkspace.shared.open(Config.path)
    }

    // MARK: hold-to-talk flow

    func onHold(structured: Bool) {
        NSLog("suara: hotkey down (\(structured ? "structured" : "plain"))")
        self.structured = structured && config.skill("structurize")
        self.spec = nil

        DispatchQueue.global().async { [config] in
            let backend = config.string("backend")
            if backend == "openai" {
                API.prewarm(base: "https://api.openai.com/v1", key: config.string("openai_api_key"))
            } else {
                API.prewarm(base: API.groqBase, key: config.string("groq_api_key"))
            }
            if config.skill("screen_assist"), !config.string("gemini_api_key").isEmpty {
                API.prewarm(base: API.geminiBase, key: config.string("gemini_api_key"))
            }
        }
        screenshot = nil
        if config.skill("screen_assist"), Screen.hasPermission() {
            DispatchQueue.global().async { [weak self] in
                self?.screenshot = Screen.captureJPEG()
            }
            scheduleLiveTriggerCheck()
        }

        if config.bool("pause_media", default: true), !pausedMedia, System.isAudioPlaying() {
            System.sendPlayPause()
            pausedMedia = true
            NSLog("suara: media paused")
        }

        do {
            try recorder.start()
        } catch {
            NSLog("suara: mic error \(error.localizedDescription)")
            overlay.flash("Microphone unavailable", seconds: 2.5)
            resumeMediaIfIdle()
            return
        }
        setTitle("🔴")
        listenLabel = self.structured ? "Listening — structured" : "Listening"
        overlay.show(listenLabel, waveform: true)
        if config.bool("sounds", default: true) { System.playSound("Tink") }
    }

    func onRelease() {
        guard recorder.recording else {
            overlay.hide()
            return
        }
        let audio = recorder.stop()
        NSLog("suara: captured %.1fs of audio", Double(audio.count) / 16000)
        setTitle("⏳")
        overlay.show("Transcribing…")
        let structuredNow = structured
        let screenshotNow = screenshot
        pendingLock.lock()
        pendingJobs += 1
        pendingLock.unlock()
        jobs.async { [weak self] in
            self?.process(audio: audio, structured: structuredNow, screenshot: screenshotNow)
            self?.pendingLock.lock()
            self?.pendingJobs -= 1
            self?.pendingLock.unlock()
        }
    }

    func scheduleLiveTriggerCheck() {
        DispatchQueue.global().asyncAfter(deadline: .now() + 2.2) { [weak self] in
            guard let self, self.recorder.recording else { return }
            let audio = Array(self.recorder.peek().prefix(16000 * 4))
            guard audio.count >= 16000 else { return }
            guard
                let text = try? API.transcribe(
                    audio, config: self.config, record: false, fast: true),
                !text.isEmpty
            else { return }
            let triggers = self.config.stringList("screen_trigger")
            guard
                let instruction = TextCleanup.screenInstruction(text, triggers: triggers),
                self.recorder.recording
            else { return }
            NSLog("suara: live trigger — screen mode armed")
            self.overlay.show(
                "\(self.listenLabel) · screen", waveform: true, symbol: "macwindow")
            // Speculative start: fire the vision call now with the partial
            // instruction; if the final transcript matches, it's already in flight.
            if let jpeg = self.screenshot {
                let speculative = SpeculativeAnswer(instruction: instruction)
                DispatchQueue.global().async {
                    speculative.result = try? API.answerAboutScreen(
                        instruction: instruction, jpeg: jpeg, config: self.config)
                    speculative.done.signal()
                }
                self.spec = speculative
            }
        }
    }

    func process(audio: [Float], structured: Bool, screenshot: Data?) {
        defer {
            refreshUsage()
            if !recorder.recording {
                setTitle("🎙")
                resumeMediaIfIdle()
            }
        }
        do {
            var text = try API.transcribe(audio, config: config)
            NSLog("suara: transcript ready (\(text.count) chars)")

            let triggers = config.stringList("screen_trigger")
            if config.skill("screen_assist"), !text.isEmpty,
                let instruction = TextCleanup.screenInstruction(text, triggers: triggers)
            {
                text = runScreenAssist(instruction: instruction, screenshot: screenshot)
            } else if structured, !text.isEmpty {
                if !recorder.recording { overlay.show("Structuring…") }
                text = API.structurize(text, config: config)
                NSLog("suara: structured (\(text.count) chars)")
            }

            if !text.isEmpty {
                System.insertText(
                    text, restoreClipboard: config.bool("restore_clipboard", default: true))
                DispatchQueue.main.async {
                    self.lastItem.title = "Last: \(String(text.prefix(60)))"
                }
                if !recorder.recording { overlay.hide() }
                if config.bool("sounds", default: true) { System.playSound("Pop") }
            } else if !recorder.recording {
                overlay.flash("Didn't catch that", seconds: 1.5)
            }
        } catch {
            NSLog("suara: transcription failed: \(error.localizedDescription)")
            if !recorder.recording {
                overlay.flash("Couldn't transcribe — try again", seconds: 2.5)
            }
        }
    }

    func runScreenAssist(instruction: String, screenshot: Data?) -> String {
        // use the speculative answer when the final instruction matches
        if let speculative = spec,
            TextCleanup.normalizedInstruction(speculative.instruction)
                == TextCleanup.normalizedInstruction(instruction)
        {
            spec = nil
            if !recorder.recording { overlay.show("Reading screen…", symbol: "macwindow") }
            _ = speculative.done.wait(timeout: .now() + 20)
            if let result = speculative.result, !result.isEmpty {
                NSLog("suara: screen assist — used speculative answer")
                return result
            }
        }
        spec = nil

        var jpeg = screenshot
        if jpeg == nil {
            guard Screen.hasPermission() else {
                NSLog("suara: screen assist — no permission")
                Screen.requestPermission()
                NSWorkspace.shared.open(
                    URL(
                        string:
                            "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
                    )!)
                overlay.flash("Turn on Screen Recording for Suara, then try again", seconds: 4)
                return ""
            }
            jpeg = Screen.captureJPEG()
        }
        guard let jpeg else {
            overlay.flash("Couldn't capture the screen", seconds: 2.5)
            return ""
        }
        if !recorder.recording { overlay.show("Reading screen…", symbol: "macwindow") }
        NSLog("suara: screen assist (\(jpeg.count / 1024) KB)")
        do {
            return try API.answerAboutScreen(
                instruction: instruction, jpeg: jpeg, config: config)
        } catch {
            NSLog("suara: screen assist failed: \(error.localizedDescription)")
            if !recorder.recording {
                overlay.flash("Couldn't read the screen — try again", seconds: 2.5)
            }
            return ""
        }
    }

    func resumeMediaIfIdle() {
        pendingLock.lock()
        let idle = pendingJobs == 0
        pendingLock.unlock()
        if pausedMedia, idle, !recorder.recording {
            pausedMedia = false
            System.sendPlayPause()
            NSLog("suara: media resumed")
        }
    }
}

@main
enum SuaraMain {
    static func main() {
        // NSLog writes to stderr; pin stderr to a file so the app is
        // debuggable no matter how it was launched (open/launchd/Finder).
        // Never log dictated text here.
        let log = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/Suara.log")
        freopen(log.path, "a", stderr)
        NSLog("suara: === launch ===")
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}
