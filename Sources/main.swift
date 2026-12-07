// Touch Hub: an always-on custom Touch Bar showing your Grok Bot bots.
import AppKit
import ApplicationServices
import CoreAudio

// MARK: - Private Touch Bar API (DFRFoundation + NSTouchBar private class methods)

enum PrivateTouchBar {
    private static let dfr = dlopen("/System/Library/PrivateFrameworks/DFRFoundation.framework/DFRFoundation", RTLD_NOW)

    static func setControlStripPresence(_ id: String, _ present: Bool) {
        typealias F = @convention(c) (CFString, Bool) -> Void
        guard let sym = dlsym(dfr, "DFRElementSetControlStripPresenceForIdentifier") else { return }
        unsafeBitCast(sym, to: F.self)(id as CFString, present)
    }

    static func showsCloseBox(_ show: Bool) {
        typealias F = @convention(c) (Bool) -> Void
        guard let sym = dlsym(dfr, "DFRSystemModalShowsCloseBoxWhenFrontMost") else { return }
        unsafeBitCast(sym, to: F.self)(show)
    }

    static func present(_ bar: NSTouchBar, trayID: String) {
        let cls: AnyClass = NSTouchBar.self
        do {
            let placement: Int64 = 1 // full width, no close box
            let sel = NSSelectorFromString("presentSystemModalTouchBar:placement:systemTrayItemIdentifier:")
            if let m = class_getClassMethod(cls, sel) {
                typealias F = @convention(c) (AnyClass, Selector, NSTouchBar, Int64, NSString) -> Void
                unsafeBitCast(method_getImplementation(m), to: F.self)(cls, sel, bar, placement, trayID as NSString)
                return
            }
        }
        let sel = NSSelectorFromString("presentSystemModalTouchBar:systemTrayItemIdentifier:")
        if let m = class_getClassMethod(cls, sel) {
            typealias F = @convention(c) (AnyClass, Selector, NSTouchBar, NSString) -> Void
            unsafeBitCast(method_getImplementation(m), to: F.self)(cls, sel, bar, trayID as NSString)
            return
        }
        let legacy = NSSelectorFromString("presentSystemModalFunctionBar:systemTrayItemIdentifier:")
        if let m = class_getClassMethod(cls, legacy) {
            typealias F = @convention(c) (AnyClass, Selector, NSTouchBar, NSString) -> Void
            unsafeBitCast(method_getImplementation(m), to: F.self)(cls, legacy, bar, trayID as NSString)
        }
    }

    static func addTrayItem(_ item: NSTouchBarItem) {
        let cls: AnyClass = NSTouchBarItem.self
        let sel = NSSelectorFromString("addSystemTrayItem:")
        guard let m = class_getClassMethod(cls, sel) else { return }
        typealias F = @convention(c) (AnyClass, Selector, NSTouchBarItem) -> Void
        unsafeBitCast(method_getImplementation(m), to: F.self)(cls, sel, item)
    }
}

// MARK: - Models

struct GrokBot: Equatable {
    let id: String; let name: String; let shape: String; let color: String
    let unread: Int; let awaiting: Bool; let pinned: Bool; let lastActivity: Double
    let lastText: String
}

// MARK: - Grok Bot data (read from the app's local persistence)

enum GrokSource {
    static let dir = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Grok Bot/sand-client-persistence")

    private static func base32Decode(_ s: String) -> String? {
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")
        var bits = 0, value = 0; var out = [UInt8]()
        for ch in s.uppercased() {
            guard let idx = alphabet.firstIndex(of: ch) else { return nil }
            value = (value << 5) | idx; bits += 5
            if bits >= 8 { bits -= 8; out.append(UInt8((value >> bits) & 0xFF)) }
        }
        return String(bytes: out, encoding: .utf8)
    }

    static func blob(_ suffix: String) -> [String: Any]? {
        guard let files = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { return nil }
        for f in files where f.hasSuffix(".blob") {
            guard let key = base32Decode(String(f.dropLast(5))), key.hasSuffix(suffix), !key.contains(".replicas.") else { continue }
            guard let data = try? Data(contentsOf: dir.appendingPathComponent(f)),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            return obj["value"] as? [String: Any]
        }
        return nil
    }

    static func bots() -> [GrokBot] {
        let pinned = Set((blob(".ui-agent-refs")?["pinnedAgentIds"] as? [String]) ?? [])
        let rows = (blob(".roster.last-roster")?["rows"] as? [[String: Any]]) ?? []
        return rows.compactMap { r in
            guard let id = r["id"] as? String, let name = r["name"] as? String,
                  (r["isHiddenFromSidebar"] as? Bool) != true, (r["isRemovedFromSidebar"] as? Bool) != true else { return nil }
            let awaiting = r["awaitingUserResponse"] != nil && !(r["awaitingUserResponse"] is NSNull)
            return GrokBot(id: id, name: name,
                           shape: r["avatarShape"] as? String ?? "", color: r["avatarColor"] as? String ?? "",
                           unread: (r["unreadCount"] as? Int ?? 0) + (r["unreadThreadCount"] as? Int ?? 0),
                           awaiting: awaiting, pinned: pinned.contains(id),
                           lastActivity: r["lastActivityAt"] as? Double ?? 0,
                           lastText: (r["lastEntry"] as? [String: Any])?["text"] as? String ?? "")
        }
        .sorted { ($0.pinned ? 1 : 0, $0.lastActivity) > ($1.pinned ? 1 : 0, $1.lastActivity) }
    }
}

// MARK: - Avatars (Grok Bot's own animated face sprites + its dark-mode gradient palette)

enum Avatar {
    static let palette: [String: (String, String)] = [
        "black": ("FFFFFF", "C2C2C2"), "brown": ("A27952", "604227"), "red": ("FF3E51", "A21826"),
        "orange": ("FF781C", "C24E00"), "yellow": ("FFA31C", "C27400"), "lemon": ("FFD91C", "C2A100"),
        "green": ("00C972", "008048"), "cyan": ("1CC3B0", "00A592"), "blue": ("2A92FE", "0E74E0"),
        "violet": ("A97EFE", "804EE0"), "magenta": ("FF5EB1", "E02A88"), "gray": ("959595", "777777"),
    ]
    static let frameCount = 29
    static let canvas = NSSize(width: 24, height: 26)
    static let body: CGFloat = 20
    private static var strips: [String: NSImage] = [:]
    private static var frames: [String: NSImage] = [:]

    static func color(_ h: String) -> NSColor { hex(h) }

    private static func hex(_ h: String) -> NSColor {
        let v = Int(h, radix: 16) ?? 0xFFFFFF
        return NSColor(srgbRed: CGFloat(v >> 16 & 0xFF) / 255, green: CGFloat(v >> 8 & 0xFF) / 255, blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    }

    private static func strip(_ shape: String) -> NSImage {
        if let s = strips[shape] { return s }
        let dir = Bundle.main.resourceURL!.appendingPathComponent("avatars")
        let img = NSImage(contentsOf: dir.appendingPathComponent("\(shape)-strip.png"))
            ?? NSImage(contentsOf: dir.appendingPathComponent("blob-strip.png")) ?? NSImage()
        strips[shape] = img
        return img
    }

    /// One colored animation frame of the bot's body.
    static func frame(shape: String, color: String, index: Int) -> NSImage {
        let key = "\(shape)-\(color)-\(index)"
        if let f = frames[key] { return f }
        let s = strip(shape)
        let side = s.size.height
        let src = NSRect(x: CGFloat(index) * side, y: 0, width: side, height: side)
        let (from, to) = palette[color] ?? palette["black"]!
        let img = NSImage(size: NSSize(width: body, height: body), flipped: false) { rect in
            NSGradient(starting: hex(from), ending: hex(to))?.draw(in: rect, angle: -90)
            s.draw(in: rect, from: src, operation: .destinationIn, fraction: 1)
            return true
        }
        frames[key] = img
        return img
    }

    /// Full button image: the body at an animation frame, lifted by `lift` points and squashed by `squash`.
    static func image(shape: String, color: String, index: Int = 0, lift: CGFloat = 0, squash: CGFloat = 0) -> NSImage {
        let f = frame(shape: shape, color: color, index: index)
        return NSImage(size: canvas, flipped: false) { _ in
            let w = body * (1 + squash), h = body * (1 - squash)
            f.draw(in: NSRect(x: (canvas.width - w) / 2, y: 1 + lift, width: w, height: h))
            return true
        }
    }
}

// MARK: - Driving Grok Bot through Accessibility (its own call buttons)

enum Grok {
    static let bundleID = "com.anysphere.sand"
    static var app: NSRunningApplication? { NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first }

    static var trusted: Bool { AXIsProcessTrusted() }
    static func askForAccess() {
        AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary)
    }

    private static func attr(_ e: AXUIElement, _ a: String) -> AnyObject? {
        var v: AnyObject?
        AXUIElementCopyAttributeValue(e, a as CFString, &v)
        return v
    }

    /// Finds a button in Grok Bot whose title/description matches one of `labels`.
    static func button(_ labels: Set<String>) -> AXUIElement? {
        guard let pid = app?.processIdentifier else { return nil }
        let root = AXUIElementCreateApplication(pid)
        AXUIElementSetAttributeValue(root, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        var queue: [AXUIElement] = [root]
        var seen = 0
        while !queue.isEmpty, seen < 8000 {
            let e = queue.removeFirst(); seen += 1
            if (attr(e, "AXRole") as? String) == "AXButton" {
                for a in ["AXDescription", "AXTitle"] {
                    if let s = attr(e, a) as? String, labels.contains(s) { return e }
                }
            }
            queue.append(contentsOf: (attr(e, "AXChildren") as? [AXUIElement]) ?? [])
        }
        return nil
    }

    @discardableResult
    static func press(_ labels: Set<String>) -> Bool {
        guard let b = button(labels) else { return false }
        return AXUIElementPerformAction(b, kAXPressAction as CFString) == .success
    }

    static let startLabels: Set<String> = ["Start voice chat"]
    static let hangUpLabels: Set<String> = ["Hang up"]
    static let muteLabels: Set<String> = ["Mute"]
    static let unmuteLabels: Set<String> = ["Unmute"]

    /// Opens the bot, presses Grok's "Start voice chat", then hands focus back.
    static func startCall(with bot: GrokBot, done: @escaping (Bool) -> Void) {
        let previous = NSWorkspace.shared.frontmostApplication
        guard let url = URL(string: "grokbot://app/v1/agent?id=\(bot.id)") else { return done(false) }
        NSWorkspace.shared.open(url)
        var tries = 0
        func attempt() {
            tries += 1
            DispatchQueue.global(qos: .userInitiated).async {
                let ok = press(startLabels)
                DispatchQueue.main.async {
                    if ok {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                            if let previous, previous.bundleIdentifier != bundleID { previous.activate() }
                        }
                        done(true)
                    } else if tries < 20 {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: attempt)
                    } else { done(false) }
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: attempt)
    }
}

// MARK: - Grok Bot audio tap (Core Audio process tap, for the live waveform)

final class GrokAudioTap {
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private let queue = DispatchQueue(label: "touchhub.audio", qos: .userInteractive)
    private let lock = NSLock()
    private var _level: Float = 0
    var level: Float { lock.lock(); defer { lock.unlock() }; return _level }
    var running: Bool { procID != nil }

    private static func get<T>(_ obj: AudioObjectID, _ selector: AudioObjectPropertySelector, _ initial: T) -> T? {
        var addr = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var value = initial
        var size = UInt32(MemoryLayout<T>.size)
        return AudioObjectGetPropertyData(obj, &addr, 0, nil, &size, &value) == noErr ? value : nil
    }

    private static func grokProcesses() -> [AudioObjectID] {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.filter { id in
            guard let bid = get(id, kAudioProcessPropertyBundleID, "" as CFString) else { return false }
            return (bid as String).hasPrefix(Grok.bundleID)
        }
    }

    private static func defaultOutputUID() -> String? {
        guard let dev = get(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice, AudioObjectID(0)),
              let uid = get(dev, kAudioDevicePropertyDeviceUID, "" as CFString) else { return nil }
        return uid as String
    }

    /// Starts listening to Grok Bot's audio output. Returns false if Grok isn't making sound yet.
    func start() -> Bool {
        guard !running else { return true }
        let procs = GrokAudioTap.grokProcesses()
        guard !procs.isEmpty, let outUID = GrokAudioTap.defaultOutputUID() else { return false }
        let desc = CATapDescription(stereoMixdownOfProcesses: procs)
        desc.uuid = UUID()
        desc.isPrivate = true
        desc.muteBehavior = .unmuted
        guard AudioHardwareCreateProcessTap(desc, &tapID) == noErr else { return false }
        let config: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Touch Hub Tap",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: outUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outUID]],
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapDriftCompensationKey: true, kAudioSubTapUIDKey: desc.uuid.uuidString]],
        ]
        guard AudioHardwareCreateAggregateDevice(config as CFDictionary, &aggregateID) == noErr else { stop(); return false }
        let status = AudioDeviceCreateIOProcIDWithBlock(&procID, aggregateID, queue) { [weak self] _, input, _, _, _ in
            guard let self else { return }
            var sum: Float = 0, count = 0
            for buf in UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input)) {
                guard let data = buf.mData else { continue }
                let n = Int(buf.mDataByteSize) / MemoryLayout<Float>.size
                let samples = data.bindMemory(to: Float.self, capacity: n)
                for i in stride(from: 0, to: n, by: 2) { sum += samples[i] * samples[i] }
                count += (n + 1) / 2
            }
            let rms = count > 0 ? sqrt(sum / Float(count)) : 0
            self.lock.lock(); self._level = max(rms, self._level * 0.85); self.lock.unlock()
        }
        guard status == noErr, AudioDeviceStart(aggregateID, procID) == noErr else { stop(); return false }
        return true
    }

    func stop() {
        if let procID {
            AudioDeviceStop(aggregateID, procID)
            AudioDeviceDestroyIOProcID(aggregateID, procID)
        }
        procID = nil
        if aggregateID != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(aggregateID) }
        if tapID != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tapID) }
        aggregateID = AudioObjectID(kAudioObjectUnknown); tapID = AudioObjectID(kAudioObjectUnknown)
        lock.lock(); _level = 0; lock.unlock()
    }
}

// MARK: - Waveform view

final class WaveformView: NSView {
    var levels = [CGFloat](repeating: 0, count: 90)
    var colors: (NSColor, NSColor) = (.white, .lightGray)

    func push(_ level: CGFloat) {
        levels.removeFirst()
        levels.append(level)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let n = levels.count
        let gap: CGFloat = 2
        let barW = max(1.5, (bounds.width - gap * CGFloat(n - 1)) / CGFloat(n))
        let mid = bounds.midY
        let gradient = NSGradient(starting: colors.0, ending: colors.1)
        for (i, l) in levels.enumerated() {
            // fade older bars toward the left edge
            let age = CGFloat(i) / CGFloat(n - 1)
            let h = max(2, min(bounds.height - 2, l * bounds.height))
            let rect = NSRect(x: CGFloat(i) * (barW + gap), y: mid - h / 2, width: barW, height: h)
            let path = NSBezierPath(roundedRect: rect, xRadius: barW / 2, yRadius: barW / 2)
            NSGraphicsContext.current?.saveGraphicsState()
            path.addClip()
            gradient?.draw(in: rect, angle: -90)
            NSColor.black.withAlphaComponent(0.75 * (1 - age)).setFill()
            rect.fill()
            NSGraphicsContext.current?.restoreGraphicsState()
        }
    }
}

// MARK: - Touch Bar UI

final class Hub: NSObject, NSTouchBarDelegate {
    static let trayID = "com.connortabora.touchhub.tray"
    static let mainID = NSTouchBarItem.Identifier("com.connortabora.touchhub.main")

    let bar = NSTouchBar()
    let container = NSView()
    let scroll = NSScrollView()
    let stack = NSStackView()
    let overlay = NSTextField(labelWithString: "")
    var bots: [GrokBot] = []
    var buttons: [String: NSButton] = [:]

    // animation state per bot id
    var blinkFrame: [String: Int] = [:]
    var bounceStart: [String: CFTimeInterval] = [:]
    var nextBlink: [String: CFTimeInterval] = [:]
    var animTimer: Timer?

    // voice call mode
    let callRow = NSStackView()
    let callAvatar = NSButton(title: "", target: nil, action: nil)
    let wave = WaveformView()
    let muteButton = NSButton(title: "Mute", target: nil, action: nil)
    let hangUpButton = NSButton(title: "Hang up", target: nil, action: nil)
    let tap = GrokAudioTap()
    var inCall: GrokBot?
    var callStarted: CFTimeInterval = 0
    var muted = false
    var suppressTapUntil: CFTimeInterval = 0
    var callCheck: Timer?

    override init() {
        super.init()
        bar.delegate = self
        bar.defaultItemIdentifiers = [Hub.mainID]
        stack.orientation = .horizontal
        stack.spacing = 6
        overlay.font = .systemFont(ofSize: 14, weight: .medium)
        overlay.textColor = .white
        overlay.drawsBackground = true
        overlay.backgroundColor = .black
        overlay.lineBreakMode = .byTruncatingTail
        overlay.isHidden = true

        callAvatar.imagePosition = .imageLeading
        callAvatar.imageHugsTitle = true
        callAvatar.target = self; callAvatar.action = #selector(openCallBot)
        callAvatar.setContentHuggingPriority(.required, for: .horizontal)
        muteButton.target = self; muteButton.action = #selector(toggleMute)
        muteButton.image = NSImage(systemSymbolName: "mic.fill", accessibilityDescription: "Mute")
        muteButton.imagePosition = .imageOnly
        muteButton.widthAnchor.constraint(equalToConstant: 56).isActive = true
        hangUpButton.target = self; hangUpButton.action = #selector(hangUp)
        hangUpButton.image = NSImage(systemSymbolName: "phone.down.fill", accessibilityDescription: "Hang up")
        hangUpButton.imagePosition = .imageOnly
        hangUpButton.bezelColor = .systemRed
        hangUpButton.widthAnchor.constraint(equalToConstant: 72).isActive = true
        wave.setContentHuggingPriority(.defaultLow, for: .horizontal)
        callRow.orientation = .horizontal
        callRow.spacing = 10
        callRow.setViews([callAvatar, wave, muteButton, hangUpButton], in: .leading)
        callRow.isHidden = true

        animTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in self?.tick() }
    }

    func touchBar(_ touchBar: NSTouchBar, makeItemForIdentifier id: NSTouchBarItem.Identifier) -> NSTouchBarItem? {
        guard id == Hub.mainID else { return nil }
        let item = NSCustomTouchBarItem(identifier: id)
        scroll.hasHorizontalScroller = false
        scroll.drawsBackground = false
        scroll.documentView = stack
        for v in [stack, scroll, callRow] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false }
        container.addSubview(scroll)
        container.addSubview(callRow)
        container.addSubview(overlay)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            stack.heightAnchor.constraint(equalTo: scroll.contentView.heightAnchor),
            scroll.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: container.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            callRow.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            callRow.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            callRow.topAnchor.constraint(equalTo: container.topAnchor),
            callRow.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            wave.heightAnchor.constraint(equalToConstant: 26),
            container.widthAnchor.constraint(equalToConstant: 1000),
            container.heightAnchor.constraint(equalToConstant: 30),
        ])
        item.view = container
        return item
    }

    // MARK: building

    func rebuild() {
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        buttons.removeAll()
        for bot in bots {
            var title = bot.name
            if bot.unread > 0 { title += "  \(bot.unread)" }
            let b = NSButton(title: title, target: self, action: #selector(tapped(_:)))
            b.identifier = NSUserInterfaceItemIdentifier(bot.id)
            b.image = Avatar.image(shape: bot.shape, color: bot.color)
            b.imagePosition = .imageLeading
            b.imageHugsTitle = true
            restoreBezel(b, bot)
            b.setContentHuggingPriority(.required, for: .horizontal)
            let press = NSPressGestureRecognizer(target: self, action: #selector(pressed(_:)))
            press.allowedTouchTypes = .direct
            press.minimumPressDuration = 0.4
            b.addGestureRecognizer(press)
            buttons[bot.id] = b
            stack.addArrangedSubview(b)
        }
    }

    private func bot(for view: NSView?) -> GrokBot? {
        guard let id = view?.identifier?.rawValue else { return nil }
        return bots.first { $0.id == id }
    }

    private func restoreBezel(_ b: NSButton, _ bot: GrokBot) {
        b.bezelColor = bot.awaiting ? .systemOrange : (bot.unread > 0 ? .systemBlue : nil)
    }

    @objc func tapped(_ sender: NSButton) {
        guard CACurrentMediaTime() > suppressTapUntil, let bot = bot(for: sender) else { return }
        if let url = URL(string: "grokbot://app/v1/agent?id=\(bot.id)") { NSWorkspace.shared.open(url) }
    }

    // MARK: hold to call

    @objc func pressed(_ g: NSPressGestureRecognizer) {
        guard g.state == .began, let button = g.view as? NSButton, let bot = bot(for: button), inCall == nil else { return }
        suppressTapUntil = CACurrentMediaTime() + 1.5
        guard Grok.trusted else {
            Grok.askForAccess()
            flash(after: button, "Turn on Touch Hub in Settings › Privacy & Security › Accessibility")
            return
        }
        button.bezelColor = .systemGreen
        flash(after: button, "Calling \(bot.name)…", hideIn: 8)
        Grok.startCall(with: bot) { [weak self] ok in
            guard let self else { return }
            self.restoreBezel(button, bot)
            if ok { self.enterCall(bot) }
            else { self.flash(after: button, "Couldn't start a voice chat with \(bot.name)") }
        }
    }

    private func enterCall(_ bot: GrokBot) {
        inCall = bot
        callStarted = CACurrentMediaTime()
        muted = false
        updateMuteButton()
        callAvatar.title = bot.name
        let (from, to) = Avatar.palette[bot.color] ?? Avatar.palette["black"]!
        wave.colors = (Avatar.color(from), Avatar.color(to))
        wave.levels = wave.levels.map { _ in 0 }
        overlay.isHidden = true
        scroll.isHidden = true
        callRow.isHidden = false
        // Poll: hook the audio tap once Grok starts making sound, and leave call mode when the call ends.
        callCheck?.invalidate()
        callCheck = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in self?.checkCall() }
    }

    private func checkCall() {
        guard inCall != nil else { return }
        if !tap.running { _ = tap.start() }
        guard CACurrentMediaTime() - callStarted > 4 else { return }
        DispatchQueue.global(qos: .utility).async {
            let live = Grok.button(Grok.hangUpLabels) != nil
            DispatchQueue.main.async { if !live { self.exitCall() } }
        }
    }

    private func exitCall() {
        callCheck?.invalidate(); callCheck = nil
        tap.stop()
        inCall = nil
        callRow.isHidden = true
        scroll.isHidden = false
    }

    @objc func hangUp() {
        DispatchQueue.global(qos: .userInitiated).async {
            Grok.press(Grok.hangUpLabels)
            DispatchQueue.main.async { self.exitCall() }
        }
    }

    @objc func toggleMute() {
        let labels = muted ? Grok.unmuteLabels : Grok.muteLabels
        DispatchQueue.global(qos: .userInitiated).async {
            let ok = Grok.press(labels)
            DispatchQueue.main.async { if ok { self.muted.toggle(); self.updateMuteButton() } }
        }
    }

    private func updateMuteButton() {
        muteButton.image = NSImage(systemSymbolName: muted ? "mic.slash.fill" : "mic.fill", accessibilityDescription: muted ? "Unmute" : "Mute")
        muteButton.bezelColor = muted ? .systemOrange : nil
    }

    @objc func openCallBot() {
        guard let bot = inCall, let url = URL(string: "grokbot://app/v1/agent?id=\(bot.id)") else { return }
        NSWorkspace.shared.open(url)
    }

    private var overlayToken = 0
    private func flash(after button: NSView, _ text: String, hideIn seconds: Double = 3) {
        container.layoutSubtreeIfNeeded()
        let x = button.convert(button.bounds, to: container).maxX + 10
        overlay.frame = NSRect(x: x, y: 0, width: max(0, container.bounds.width - x), height: container.bounds.height)
        overlay.stringValue = text
        overlay.isHidden = false
        overlayToken += 1
        let token = overlayToken
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            guard let self, token == self.overlayToken else { return }
            self.overlay.isHidden = true
        }
    }

    // MARK: animation

    private func blinkStep(_ id: String, _ now: CFTimeInterval) -> Int? {
        if nextBlink[id] == nil { nextBlink[id] = now + Double.random(in: 1...6) }
        var frame = blinkFrame[id]
        if frame == nil, now >= nextBlink[id]! { frame = 0 }
        if let f = frame {
            if f + 1 >= Avatar.frameCount { frame = nil; nextBlink[id] = now + Double.random(in: 4...10) }
            else { frame = f + 1 }
        }
        blinkFrame[id] = frame
        return frame
    }

    private func tick() {
        let now = CACurrentMediaTime()

        if let bot = inCall {
            // Call mode: the waveform follows Grok's voice and the avatar bobs along with it.
            let raw = CGFloat(tap.level)
            let level = min(1, pow(raw * 6, 0.6))
            wave.push(level)
            let frame = blinkStep(bot.id, now) ?? 0
            callAvatar.image = Avatar.image(shape: bot.shape, color: bot.color, index: frame, lift: level * 4, squash: -level * 0.08)
            return
        }

        for bot in bots {
            guard let b = buttons[bot.id] else { continue }
            let frame = blinkStep(bot.id, now)
            var lift: CGFloat = 0, squash: CGFloat = 0
            if let start = bounceStart[bot.id] {
                let t = (now - start) / 1.1
                if t >= 1 { bounceStart[bot.id] = nil } else {
                    let hop = abs(sin(t * 3 * .pi))
                    lift = CGFloat(hop * 5 * (1 - t))
                    squash = hop < 0.25 ? CGFloat((0.25 - hop) * 0.6 * (1 - t)) : CGFloat(-0.06 * hop * (1 - t))
                }
            }
            let animating = frame != nil || bounceStart[bot.id] != nil
            if animating || b.toolTip != "rest" {
                b.image = Avatar.image(shape: bot.shape, color: bot.color, index: frame ?? 0, lift: lift, squash: squash)
                b.toolTip = animating ? nil : "rest"
            }
        }
    }

    private func celebrate(_ bot: GrokBot) {
        bounceStart[bot.id] = CACurrentMediaTime()
        let haptic = NSHapticFeedbackManager.defaultPerformer
        haptic.perform(.levelChange, performanceTime: .now)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) { haptic.perform(.levelChange, performanceTime: .now) }
    }

    // MARK: refresh

    func refresh() {
        let fresh = GrokSource.bots()
        guard fresh != bots else { return }
        let old = Dictionary(uniqueKeysWithValues: bots.map { ($0.id, $0) })
        let key: (GrokBot) -> String = { "\($0.id)\($0.name)\($0.unread)\($0.awaiting)\($0.shape)\($0.color)" }
        let structural = fresh.map(key) != bots.map(key)
        bots = fresh
        if structural { rebuild() }
        for bot in fresh where bot.id != inCall?.id {
            guard let prev = old[bot.id], !bot.lastText.isEmpty, bot.lastText != prev.lastText,
                  bot.lastActivity > prev.lastActivity else { continue }
            celebrate(bot)
        }
    }

    func show() { PrivateTouchBar.present(bar, trayID: Hub.trayID) }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate {
    let hub = Hub()
    var timer: Timer?

    func applicationDidFinishLaunching(_ note: Notification) {
        hub.refresh()

        // Control Strip button to bring the bar back if it ever gets dismissed.
        let tray = NSCustomTouchBarItem(identifier: NSTouchBarItem.Identifier(Hub.trayID))
        let img = NSImage(systemSymbolName: "square.grid.2x2.fill", accessibilityDescription: "Touch Hub")
        tray.view = NSButton(image: img ?? NSImage(), target: self, action: #selector(present))
        PrivateTouchBar.addTrayItem(tray)
        PrivateTouchBar.setControlStripPresence(Hub.trayID, true)
        PrivateTouchBar.showsCloseBox(false)

        present()

        // Always on: re-assert whenever the frontmost app changes.
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(present),
            name: NSWorkspace.didActivateApplicationNotification, object: nil)
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in self?.hub.refresh() }
    }

    @objc func present() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { self.hub.show() }
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
