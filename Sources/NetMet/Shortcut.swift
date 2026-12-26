import AppKit
import Carbon.HIToolbox

/// A key with modifiers that works in every program.
struct Shortcut: Equatable {
    static let usableModifiers: NSEvent.ModifierFlags = [.control, .option, .shift, .command]
    /// In the order in which macOS writes them.
    private static let symbols: [(NSEvent.ModifierFlags, String)] = [(.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
    private static let functionKeys = [
        kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
        kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20,
    ]
    /// Keys that type nothing visible.
    private static let names = [
        kVK_Return: "↩", kVK_ANSI_KeypadEnter: "⌅", kVK_Tab: "⇥", kVK_Space: "Leertaste", kVK_Escape: "⎋",
        kVK_Delete: "⌫", kVK_ForwardDelete: "⌦", kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓", kVK_Help: "Hilfe",
    ]

    let keyCode: UInt16
    let modifiers: NSEvent.ModifierFlags
    /// What is printed on the key.
    let key: String

    /// Fails for keys that are needed for typing. With ⌥ alone, German keyboards type characters such as @.
    init?(keyCode: UInt16, modifiers: NSEvent.ModifierFlags, key: String) {
        let modifiers = modifiers.intersection(Self.usableModifiers)
        guard Self.functionKeys.contains(Int(keyCode)) || !modifiers.isDisjoint(with: [.control, .command]) else { return nil }
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.key = key
    }

    /// `event` must be a pressed key.
    init?(event: NSEvent) {
        self.init(keyCode: event.keyCode, modifiers: event.modifierFlags, key: Self.label(of: event))
    }

    init?(stored: [String: Any]) {
        guard let keyCode = (stored["keyCode"] as? Int).flatMap(UInt16.init(exactly:)),
              let modifiers = (stored["modifiers"] as? Int).flatMap(UInt.init(exactly:)),
              let key = stored["key"] as? String else { return nil }
        self.init(keyCode: keyCode, modifiers: NSEvent.ModifierFlags(rawValue: modifiers), key: key)
    }

    var stored: [String: Any] {
        ["keyCode": Int(keyCode), "modifiers": Int(modifiers.rawValue), "key": key]
    }

    var title: String { Self.title(of: modifiers) + key }

    static func title(of modifiers: NSEvent.ModifierFlags) -> String {
        symbols.filter { modifiers.contains($0.0) }.map { $0.1 }.joined()
    }

    private static func label(of event: NSEvent) -> String {
        let code = Int(event.keyCode)
        if let number = functionKeys.firstIndex(of: code) { return "F\(number + 1)" }
        if let name = names[code] { return name }
        for text in [event.characters(byApplyingModifiers: []), event.charactersIgnoringModifiers] {
            guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters)), !text.isEmpty else { continue }
            // "ß" would turn into "SS".
            let upper = text.uppercased()
            return upper.count == text.count ? upper : text
        }
        // An accent that waits for a letter types nothing on its own.
        return "Taste \(code)"
    }
}

/// Tells macOS about a shortcut, for as long as this object lives. Needs no permission, as macOS only reports this one key.
@MainActor
final class HotKey {
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let onPress: @MainActor () -> Void

    /// Fails if macOS refuses the shortcut.
    init?(_ shortcut: Shortcut, onPress: @escaping @MainActor () -> Void) {
        self.onPress = onPress
        var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let installed = InstallEventHandler(GetEventDispatcherTarget(), { _, _, context in
            guard let context else { return OSStatus(eventNotHandledErr) }
            let hotKey = Unmanaged<HotKey>.fromOpaque(context).takeUnretainedValue()
            // Such events arrive in the main event loop.
            MainActor.assumeIsolated { hotKey.onPress() }
            return noErr
        }, 1, &pressed, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard installed == noErr else { return nil }

        let carbonModifiers: [(NSEvent.ModifierFlags, Int)] = [(.control, controlKey), (.option, optionKey), (.shift, shiftKey), (.command, cmdKey)]
        let modifiers = carbonModifiers.filter { shortcut.modifiers.contains($0.0) }.reduce(0) { $0 | $1.1 }
        let id = EventHotKeyID(signature: 0x4E4D_6574, id: 1) // "NMet"
        let registered = RegisterEventHotKey(UInt32(shortcut.keyCode), UInt32(modifiers), id, GetEventDispatcherTarget(), 0, &hotKey)
        guard registered == noErr else { return nil }
    }

    deinit {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let handler { RemoveEventHandler(handler) }
    }
}

/// The shortcut that switches the overlay on and off. There is none until the user chooses one.
@MainActor
final class OverlayShortcut {
    static let key = "overlayShortcut"

    private(set) var shortcut: Shortcut?
    private var registration: AnyObject?
    private let defaults: UserDefaults
    private let register: @MainActor (Shortcut) -> AnyObject?

    /// The shortcut works while the object from `register` lives.
    init(defaults: UserDefaults = .standard, register: @escaping @MainActor (Shortcut) -> AnyObject?) {
        self.defaults = defaults
        self.register = register
        shortcut = defaults.dictionary(forKey: Self.key).flatMap(Shortcut.init(stored:))
        registration = shortcut.flatMap { register($0) }
        isActive = registration != nil
    }

    /// False if macOS refused the shortcut.
    private(set) var isActive: Bool

    /// Returns false and keeps the old shortcut if macOS refuses the new one.
    func choose(_ new: Shortcut) -> Bool {
        if new == shortcut, registration != nil { return true }
        guard let registration = register(new) else { return false }
        self.registration = registration
        isActive = true
        shortcut = new
        defaults.set(new.stored, forKey: Self.key)
        return true
    }

    /// The chosen keys, such as "⌃⌘K".
    var keys: String? {
        shortcut.map { isActive ? $0.title : "\($0.title) (nicht verfügbar)" }
    }

    /// While a new shortcut is recorded, the old one must reach the view and leave the overlay alone.
    func pause() { registration = nil }

    func resume() {
        guard registration == nil else { return }
        registration = shortcut.flatMap { register($0) }
        isActive = registration != nil
    }

    func remove() {
        registration = nil
        isActive = false
        shortcut = nil
        defaults.removeObject(forKey: Self.key)
    }
}

/// The window that waits for the keys of a new shortcut.
@MainActor
final class ShortcutPanel: NSObject, NSWindowDelegate {
    private let panel: NSPanel
    private let recorder: ShortcutRecorder

    init(shortcut: OverlayShortcut) {
        recorder = ShortcutRecorder(shortcut: shortcut)
        panel = NSPanel(contentRect: recorder.frame, styleMask: [.titled, .closable, .nonactivatingPanel], backing: .buffered, defer: true)
        super.init()
        // Until the window has the focus.
        recorder.cancel()
        panel.delegate = self
        panel.title = "Tastenkombination fürs Overlay"
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.contentView = recorder
        recorder.onClose = { [weak panel] in panel?.close() }
    }

    func show() {
        let mouse = NSEvent.mouseLocation
        if let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main {
            let area = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: area.midX - panel.frame.width / 2, y: area.midY - panel.frame.height / 2))
        }
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(recorder)
    }

    func windowDidBecomeKey(_ notification: Notification) { recorder.reset() }
    func windowDidResignKey(_ notification: Notification) { recorder.cancel() }
}

/// Takes a new shortcut from the keyboard events of any view that has the focus. The view passes on what it gets in
/// `performKeyEquivalent` (keys with ⌘ or ⌃), `keyDown`, `keyUp` and `flagsChanged`. The old shortcut does nothing
/// meanwhile, so `cancel` has to follow when the view goes away or loses the focus.
@MainActor
final class ShortcutRecording {
    enum Reaction {
        /// `keys` and `hint` may have changed.
        case handled
        /// The shortcut was saved or removed. The recording can go or take another one.
        case chosen
        /// The user has pressed Escape. The old shortcut works again.
        case done
    }

    static let hint = "Tasten drücken und loslassen. ⌫ entfernt sie, Esc bricht ab."
    static let savedHint = "Gespeichert. Gilt in allen Programmen."
    static let removedHint = "Entfernt."
    static let invalidHint = "Bitte ⌘ oder ⌃ dazunehmen oder F1 bis F20 wählen."
    static let refusedHint = "macOS nimmt diese Tasten nicht an. Bitte andere wählen."

    /// The keys that are held, otherwise the chosen ones.
    private(set) var keys: String?
    /// What to do, or what was wrong.
    private(set) var hint = ShortcutRecording.hint
    private let shortcut: OverlayShortcut
    /// Pressed, but not released yet. Holding the keys would otherwise switch the overlay right away.
    private var pending: Shortcut?

    init(shortcut: OverlayShortcut) {
        self.shortcut = shortcut
        keys = shortcut.keys
        shortcut.pause()
    }

    /// Leaves everything as it was, or as it was chosen last. Does no harm if the recording is done.
    func cancel() {
        pending = nil
        shortcut.resume()
        keys = shortcut.keys
    }

    func handle(_ event: NSEvent) -> Reaction {
        switch event.type {
        case .keyDown:
            if !event.isARepeat { return press(event) }
        case .keyUp:
            if event.keyCode == pending?.keyCode { return save() }
        case .flagsChanged:
            let modifiers = event.modifierFlags.intersection(Shortcut.usableModifiers)
            if pending != nil {
                // While ⌘ is held, macOS does not report that another key was released.
                if modifiers.isEmpty { return save() }
            } else {
                keys = modifiers.isEmpty ? shortcut.keys : Shortcut.title(of: modifiers)
            }
        default:
            break
        }
        return .handled
    }

    private func press(_ event: NSEvent) -> Reaction {
        if event.modifierFlags.isDisjoint(with: Shortcut.usableModifiers) {
            switch Int(event.keyCode) {
            case kVK_Escape:
                cancel()
                return .done
            case kVK_Delete, kVK_ForwardDelete:
                shortcut.remove()
                finish(Self.removedHint)
                return .chosen
            default:
                break
            }
        }
        if let pressed = Shortcut(event: event) {
            pending = pressed
            keys = pressed.title
            hint = Self.hint
        } else {
            finish(Self.invalidHint)
        }
        return .handled
    }

    private func save() -> Reaction {
        guard let pending else { return .handled }
        let isChosen = shortcut.choose(pending)
        finish(isChosen ? Self.savedHint : Self.refusedHint)
        return isChosen ? .chosen : .handled
    }

    private func finish(_ hint: String) {
        pending = nil
        keys = shortcut.keys
        self.hint = hint
    }
}

/// Shows the recording in a window of its own.
final class ShortcutRecorder: NSView {
    var onClose: () -> Void = {}
    let keysLabel = NSTextField(labelWithString: "")
    let hintLabel = NSTextField(wrappingLabelWithString: "")
    private let shortcut: OverlayShortcut
    private var recording: ShortcutRecording

    init(shortcut: OverlayShortcut) {
        self.shortcut = shortcut
        recording = ShortcutRecording(shortcut: shortcut)
        super.init(frame: NSRect(x: 0, y: 0, width: 340, height: 120))
        keysLabel.font = .systemFont(ofSize: 28, weight: .medium)
        keysLabel.alignment = .center
        keysLabel.frame = NSRect(x: 16, y: 66, width: 308, height: 38)
        hintLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        hintLabel.textColor = .secondaryLabelColor
        hintLabel.alignment = .center
        hintLabel.isSelectable = false
        hintLabel.frame = NSRect(x: 16, y: 14, width: 308, height: 44)
        addSubview(keysLabel)
        addSubview(hintLabel)
        showRecording()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func reset() {
        recording = ShortcutRecording(shortcut: shortcut)
        showRecording()
    }

    func cancel() {
        recording.cancel()
        showRecording()
    }

    private func showRecording() {
        keysLabel.stringValue = recording.keys ?? "Keine"
        hintLabel.stringValue = recording.hint
    }

    private func record(_ event: NSEvent) {
        switch recording.handle(event) {
        case .handled, .chosen: showRecording()
        case .done: onClose()
        }
    }

    override var acceptsFirstResponder: Bool { true }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.type == .keyDown else { return false }
        record(event)
        return true
    }

    override func keyDown(with event: NSEvent) { record(event) }
    override func keyUp(with event: NSEvent) { record(event) }
    override func flagsChanged(with event: NSEvent) { record(event) }
}
