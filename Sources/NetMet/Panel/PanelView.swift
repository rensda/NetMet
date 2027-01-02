import AppKit
import Carbon.HIToolbox
import NetMetCore

/// Shows the panel and reacts to mouse and keyboard. `PanelScene` does the drawing.
@MainActor
final class PanelView: NSView {
    /// Changes of the view itself, such as another tab, are in here too.
    private(set) var state = PanelState()
    /// Everything that has an effect outside of the panel, and also when another part of the panel is visible.
    var onAction: (PanelAction) -> Void = { _ in }
    var onClose: () -> Void = {}
    /// The mouse drags the edges of the window to this place.
    var onResize: (NSRect) -> Void = { _ in }
    /// The mouse has let go of them. Gets the size from before.
    var onResized: (NSSize) -> Void = { _ in }
    /// The mouse has pressed an empty spot of the pinned panel, which moves the window.
    var onMove: (NSEvent) -> Void = { _ in }
    /// On the screen. Unlike the place in an event, it does not depend on where the window is at that moment.
    var mouseLocation: @MainActor () -> NSPoint = { NSEvent.mouseLocation }
    /// While there is one, it gets all keys. A click ends it, and so does everything else that hides its row.
    private(set) var recording: ShortcutRecording? {
        didSet {
            // The old shortcut has to work again. This does no harm if a new one was chosen.
            oldValue?.cancel()
            showRecording()
        }
    }

    private static let animationTime = 0.12
    /// The mouse moves a little during a click, too.
    private static let dragThreshold: CGFloat = 4

    private var cachedItems: [PanelItem]?
    /// A pressed tab, which may get dragged.
    private var grip: (device: PanelDevice, mouse: NSPoint, left: CGFloat, order: SegmentOrder)?
    /// While the mouse holds the edges of the window.
    private var resizing: PanelResize?
    /// The tabs that slide to their place, and where they started.
    private var slides: [PanelDevice: (from: CGFloat, start: TimeInterval)] = [:]
    private var animation: Timer?
    /// Kept here, because the view does not hold on to them.
    private var toolTips: [(rect: NSRect, text: NSString)] = []
    private var elements: [String: PanelElement] = [:]

    init() {
        super.init(frame: NSRect(origin: .zero, size: PanelScene.size))
        wantsLayer = true
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: State

    func update(_ change: (inout PanelState) -> Void) {
        change(&state)
        // The selected tab can disappear, and lists can get shorter.
        if !state.devices.contains(state.device) { state.device = state.devices.first ?? .network }
        if state.page != nil || state.device != .cooling { state.showsHiddenFans = false }
        if let id = state.renaming?.id, state.page != nil || state.device != .cooling || !state.listedFans.contains(where: { $0.id == id }) { state.renaming = nil }
        let layout = state.layout
        state.sourceScroll = max(0, min(state.sourceScroll, state.sourceScrollLimit))
        state.scroll = max(0, min(state.scroll, layout.scrollLimit))
        cachedItems = nil
        needsDisplay = true
    }

    /// Call after new samples have come in.
    func updateLabels() {
        update { $0.labels[$0.device] = PanelScene.labels($0) }
        updateToolTips()
    }

    /// Call when the window has got another size.
    func fit(_ size: NSSize, isMaximized: Bool) {
        update { state in
            state.size = size
            state.isMaximized = isMaximized
            state.mouse = nil
        }
        updateTexts()
    }

    /// Call when everything in the panel has changed, for example its language.
    func updateTexts() {
        updateLabels()
        // VoiceOver holds on to them, and they are different now.
        for item in items { elements[item.id]?.show(item) }
        NSAccessibility.post(element: self, notification: .layoutChanged)
    }

    /// Back to the chart, as if the panel had never been used.
    func reset() {
        endDrag(isCancelled: true)
        resizing = nil
        recording = nil
        finishRenaming()
        update { state in
            state.page = nil
            state.shortcutHint = nil
            state.list = nil
            state.hovered = nil
            state.pressed = nil
            state.focused = nil
            state.showsFocus = false
            state.mouse = nil
            state.scroll = 0
            state.sourceScroll = 0
            state.showsHiddenFans = false
        }
    }

    /// The user has turned to something else, but the panel stays open. What needs the keyboard ends.
    func settle() {
        recording = nil
        finishRenaming()
        update { state in
            if state.list != nil { state.hovered = nil }
            state.list = nil
            state.showsFocus = false
        }
        updateToolTips()
    }

    var items: [PanelItem] {
        if let cachedItems { return cachedItems }
        let canvas = PanelCanvas(context: nil)
        PanelScene(state: state, canvas: canvas).draw()
        cachedItems = canvas.items
        return canvas.items
    }

    /// They win over everything that lies below.
    private func edges(at point: NSPoint) -> PanelEdges { state.isMaximized ? [] : PanelEdges.at(point, in: state.size) }

    private func item(at point: NSPoint) -> PanelItem? {
        guard edges(at: point).isEmpty else { return nil }
        return items.last { $0.canFocus && $0.frame.contains(point) && $0.clip.contains(point) && (state.list == nil || $0.role == .menuItem) }
    }

    private func item(_ id: String?) -> PanelItem? { id.flatMap { id in items.last { $0.id == id } } }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let canvas = PanelCanvas(context: context)
        PanelScene(state: state, canvas: canvas).draw()
        cachedItems = canvas.items
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    // MARK: Actions

    private func perform(_ action: PanelAction) {
        recording = nil
        finishRenaming()
        if state.shortcutHint != nil { update { $0.shortcutHint = nil } }
        switch action {
        case .show(let device):
            update { state in
                state.device = device
                state.page = nil
                state.scroll = 0
                state.sourceScroll = 0
                state.mouse = nil
            }
            updateLabels()
        case .toggle(let page):
            update { state in
                state.page = state.page == page ? nil : page
                state.scroll = 0
                state.mouse = nil
            }
        case .open(let list):
            update { state in
                state.list = state.list == list ? nil : list
                state.mouse = nil
                let selected = list.choices.firstIndex(where: state.settings.contains) ?? 0
                // With the mouse, the row below it gets marked.
                state.hovered = state.showsFocus ? PanelScene.id(entry: selected) : nil
            }
        case .choose:
            update { state in
                if state.list != nil { state.hovered = nil }
                state.list = nil
            }
        case .editFanName(let id):
            guard let fan = state.readings.fans.first(where: { $0.id == id }) else { break }
            update { state in
                state.hovered = nil
                state.mouse = nil
                state.focused = PanelScene.id(nameOf: id)
                state.renaming = PanelState.Renaming(id: id, text: state.settings.fans.name(of: fan))
            }
        case .toggleHiddenFans:
            update { $0.showsHiddenFans.toggle() }
        case .toggleMaximized:
            resizing = nil
        default:
            break
        }
        updateToolTips()
        let rows = state.listedFans.map(\.id)
        onAction(action)
        if case .hideFan(let id) = action { moveFocus(from: id, in: rows) }
        if case .editFanName = action {
            if let field = item(PanelScene.nameField).map(element) { NSAccessibility.post(element: field, notification: .focusedUIElementChanged) }
            return
        }
        if let id = state.focused, let element = elements[id] {
            NSAccessibility.post(element: element, notification: .valueChanged)
        }
    }

    /// The row of a fan has gone or moved. The focus goes to the one that took its place.
    private func moveFocus(from fan: String, in rows: [String]) {
        updateToolTips()
        guard state.focused == PanelScene.id(eyeOf: fan), let index = rows.firstIndex(of: fan), state.listedFans.map(\.id) != rows else { return }
        let left = rows.filter { $0 != fan }
        let next = left.isEmpty ? PanelScene.hiddenFans : PanelScene.id(eyeOf: left[min(index, left.count - 1)])
        update { $0.focused = next }
        if let item = item(next) {
            scrollIntoView(item)
            NSAccessibility.post(element: element(item), notification: .focusedUIElementChanged)
        }
    }

    // MARK: Mouse

    private func point(_ event: NSEvent) -> NSPoint { convert(event.locationInWindow, from: nil) }

    /// Only draws again if something looks different.
    private func hover(_ point: NSPoint?) {
        let hovered = point.flatMap { item(at: $0) }?.id
        var mouse: NSPoint?
        if let point, state.list == nil, state.drag == nil, let grid = PanelScene.grid(state), grid.contains(point), visibleBody.contains(point) { mouse = point }
        if hovered != state.hovered || mouse != state.mouse {
            update { state in
                state.hovered = hovered
                state.mouse = mouse
            }
        }
    }

    private var visibleBody: NSRect { state.layout.body.offsetBy(dx: 1, dy: 1) }

    override func mouseMoved(with event: NSEvent) { hover(point(event)) }
    override func mouseEntered(with event: NSEvent) { hover(point(event)) }
    override func mouseExited(with event: NSEvent) { hover(nil) }

    override func mouseDown(with event: NSEvent) {
        let point = point(event)
        recording = nil
        // A click into the field changes nothing.
        if let field = item(PanelScene.nameField), self.edges(at: point).isEmpty, field.frame.contains(point), field.clip.contains(point) { return }
        finishRenaming()
        let edges = edges(at: point)
        if !edges.isEmpty, let window { return startResizing(edges, of: window) }
        let hit = item(at: point)
        if state.list != nil, hit == nil {
            update { state in
                state.list = nil
                state.pressed = nil
            }
            return hover(point)
        }
        update { state in
            state.showsFocus = false
            state.pressed = hit?.id
            if let hit, hit.role != .menuItem { state.focused = hit.id }
        }
        guard let hit else {
            if state.isPinned, !state.isMaximized {
                hover(nil)
                onMove(event)
            }
            return
        }
        if hit.role == .slider { slide(to: point, in: hit.frame) }
        if case .show(let device)? = hit.action { grip = (device, point, hit.frame.minX - 1, state.order) }
    }

    override func mouseDragged(with event: NSEvent) {
        if let resizing { return resize(resizing) }
        let point = point(event)
        if let slider = item(state.pressed), slider.role == .slider { return slide(to: point, in: slider.frame) }
        guard let grip else { return hover(point) }
        if state.drag == nil, hypot(point.x - grip.mouse.x, point.y - grip.mouse.y) < Self.dragThreshold { return }
        drag(grip.device, to: grip.left + point.x - grip.mouse.x)
    }

    override func mouseUp(with event: NSEvent) {
        if let resizing {
            resize(resizing)
            self.resizing = nil
            return onResized(resizing.frame.size)
        }
        let point = point(event)
        let place = window?.frame
        let pressed = state.pressed
        let wasDragged = state.drag != nil
        endDrag(isCancelled: false)
        update { $0.pressed = nil }
        if !wasDragged, let item = item(at: point), item.id == pressed, item.role != .slider, let action = item.action { perform(action) }
        // Maximized or restored, the window is somewhere else now.
        hover(window?.frame == place ? point : nil)
    }

    private func startResizing(_ edges: PanelEdges, of window: NSWindow) {
        resizing = PanelResize(edges: edges, frame: window.frame, mouse: mouseLocation())
        update { state in
            state.list = nil
            state.hovered = nil
            state.pressed = nil
            state.mouse = nil
            state.showsFocus = false
        }
        updateToolTips()
    }

    private func resize(_ resizing: PanelResize) {
        // The mouse can be faster than the window, and then it is over something else for a moment.
        resizing.edges.cursor.set()
        let frame = resizing.frame(mouse: mouseLocation())
        if frame != window?.frame { onResize(frame) }
    }

    override func resetCursorRects() {
        guard !state.isMaximized else { return }
        for (edges, frame) in PanelEdges.zones(in: state.size) { addCursorRect(frame, cursor: edges.cursor) }
    }

    private func slide(to point: NSPoint, in frame: NSRect) {
        let transparency = PanelScene.transparency(at: point.x - frame.minX)
        if transparency != state.transparency { setTransparency(transparency) }
    }

    private func setTransparency(_ value: Double) {
        let value = min(max(value, 0), Overlay.maximumTransparency)
        update { $0.transparency = value }
        perform(.setTransparency(value))
    }

    override func scrollWheel(with event: NSEvent) {
        let point = point(event)
        guard state.list == nil, state.drag == nil, resizing == nil, event.scrollingDeltaY != 0 else { return }
        // A wheel moves one row for every notch.
        let distance = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : (event.scrollingDeltaY > 0 ? 1 : -1) * PanelScene.rowHeight
        if let list = PanelScene.sourceList(state), list.contains(point) {
            update { $0.sourceScroll -= distance }
        } else if state.layout.scrollLimit > 0 {
            update { $0.scroll -= distance }
        } else {
            return
        }
        hover(point)
        updateToolTips()
    }

    // MARK: Dragging tabs

    private func drag(_ device: PanelDevice, to left: CGFloat) {
        let devices = state.devices
        guard let index = devices.firstIndex(of: device) else { return }
        let layout = state.layout
        let left = min(max(left, 0), layout.width - layout.tabFrame(index, of: devices.count).width)
        update { state in
            state.drag = PanelDrag(device: device, left: left)
            state.hovered = nil
            state.mouse = nil
        }
        let target = PanelDrag.target(left: left, count: devices.count, width: layout.width)
        guard target != index else { return }
        reorder(state.order(moving: device, to: target))
        onAction(.setOrder(state.order, isFinal: false))
    }

    /// The order is only saved when the mouse lets go. Escape brings the old one back.
    private func endDrag(isCancelled: Bool) {
        guard let grip else { return }
        self.grip = nil
        guard let drag = state.drag else { return }
        let order = isCancelled ? grip.order : state.order
        reorder(order, from: [drag.device: drag.left])
        update { $0.drag = nil }
        onAction(.setOrder(order, isFinal: true))
    }

    /// Lets the tabs slide from where they are now to their new places.
    private func reorder(_ order: SegmentOrder, from lifted: [PanelDevice: CGFloat] = [:]) {
        var before: [PanelDevice: CGFloat] = [:]
        let old = state.devices
        for (index, device) in old.enumerated() {
            before[device] = lifted[device] ?? state.tabPositions[device] ?? state.layout.tabFrame(index, of: old.count).minX
        }
        update { $0.order = order }
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let new = state.devices
        for (index, device) in new.enumerated() {
            guard let from = before[device], from != state.layout.tabFrame(index, of: new.count).minX else { continue }
            slides[device] = (from, now)
        }
        guard !slides.isEmpty, animation == nil else { return }
        let timer = Timer(timeInterval: 1 / 60, target: self, selector: #selector(animate), userInfo: nil, repeats: true)
        animation = timer
        RunLoop.main.add(timer, forMode: .common)
        animate()
    }

    @objc private func animate() {
        let now = ProcessInfo.processInfo.systemUptime
        let devices = state.devices
        var positions: [PanelDevice: CGFloat] = [:]
        for (device, slide) in slides {
            let progress = (now - slide.start) / Self.animationTime
            guard progress < 1, let index = devices.firstIndex(of: device) else {
                slides[device] = nil
                continue
            }
            let rest = CGFloat(pow(1 - progress, 3))
            let end = state.layout.tabFrame(index, of: devices.count).minX
            positions[device] = end + (slide.from - end) * rest
        }
        update { $0.tabPositions = positions }
        if slides.isEmpty {
            animation?.invalidate()
            animation = nil
        }
    }

    // MARK: Keyboard

    /// From now on all keys belong to a new shortcut.
    func record(_ recording: ShortcutRecording) { self.recording = recording }

    private func showRecording() {
        update { $0.recording = recording.map { PanelState.Recording(keys: $0.keys ?? "Keine", hint: $0.hint) } }
    }

    /// Returns whether the event belongs to a new shortcut.
    private func record(_ event: NSEvent) -> Bool {
        guard let recording else { return false }
        switch recording.handle(event) {
        case .handled:
            showRecording()
            return true
        case .chosen:
            self.recording = nil
            update { $0.shortcutHint = recording.hint }
            NSAccessibility.post(element: self, notification: .announcementRequested, userInfo: [.announcement: tr(recording.hint)])
        case .done:
            self.recording = nil
        }
        onAction(.endRecording)
        return true
    }

    // MARK: Renaming

    /// The key goes into the name of a fan. Returns whether one is being edited.
    private func rename(_ event: NSEvent) -> Bool {
        guard let renaming = state.renaming else { return false }
        // What is typed replaces the selected old name.
        var text = renaming.isOld ? "" : renaming.text
        switch Int(event.keyCode) {
        case kVK_Escape:
            if !event.isARepeat { endRenaming() }
            return true
        case kVK_Tab:
            let fans = state.listedFans.map(\.id)
            let next = (fans.firstIndex(of: renaming.id) ?? 0) + (event.modifierFlags.contains(.shift) ? -1 : 1)
            finishRenaming()
            guard fans.indices.contains(next) else { return true }
            perform(.editFanName(fans[next]))
            if let field = item(PanelScene.nameField) { scrollIntoView(field) }
            return true
        case kVK_Return, kVK_ANSI_KeypadEnter:
            // The key that has chosen the fan can still be held.
            if !event.isARepeat { finishRenaming() }
            return true
        case kVK_Delete:
            if event.modifierFlags.contains(.command) { text = "" } else if !text.isEmpty { text.removeLast() }
        default:
            guard event.modifierFlags.isDisjoint(with: [.command, .control]) else { return true }
            // Arrows and function keys have characters for private use.
            let typed = (event.characters ?? "").unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) && !(0xF700...0xF8FF).contains($0.value) }
            // A space at the start would vanish anyway.
            guard !typed.isEmpty, !text.isEmpty || typed.first != " " else { return true }
            text = String((text + String(String.UnicodeScalarView(typed))).prefix(FanSettings.maximumLength))
        }
        update { $0.renaming = PanelState.Renaming(id: renaming.id, text: text, isOld: false) }
        if let field = item(PanelScene.nameField).map(element) { NSAccessibility.post(element: field, notification: .valueChanged) }
        return true
    }

    /// Keeps what was typed.
    private func finishRenaming() {
        guard let renaming = state.renaming else { return }
        endRenaming()
        if !renaming.isOld { onAction(.renameFan(renaming.id, renaming.text)) }
    }

    private func endRenaming() {
        update { $0.renaming = nil }
        NSAccessibility.post(element: self, notification: .focusedUIElementChanged)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.type == .keyDown else { return super.performKeyEquivalent(with: event) }
        if record(event) { return true }
        // Without a menu bar of its own, NetMet has to do this itself.
        if event.modifierFlags.intersection(Shortcut.usableModifiers) == .command, event.charactersIgnoringModifiers?.lowercased() == "q" {
            perform(.quit)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func keyUp(with event: NSEvent) {
        if !record(event) { super.keyUp(with: event) }
    }

    override func flagsChanged(with event: NSEvent) {
        if !record(event) { super.flagsChanged(with: event) }
    }

    override func keyDown(with event: NSEvent) {
        if record(event) || rename(event) { return }
        let code = Int(event.keyCode)
        // Held down, it would end one thing after the other, and then close the panel.
        if code == kVK_Escape {
            if !event.isARepeat { cancel() }
            return
        }
        guard state.drag == nil, resizing == nil else { return }
        // Held down, they would switch on and off all the time.
        if event.isARepeat, [kVK_Space, kVK_Return, kVK_ANSI_KeypadEnter].contains(code) { return }
        if state.list != nil { return pressInList(code) }
        switch code {
        case kVK_Tab: moveFocus(event.modifierFlags.contains(.shift) ? -1 : 1)
        case kVK_Space, kVK_Return, kVK_ANSI_KeypadEnter:
            // The first press only shows what it would press.
            guard state.showsFocus else { return moveFocus(0) }
            if let item = item(state.focused), item.canFocus, item.role != .slider, let action = item.action { perform(action) }
        case kVK_LeftArrow: arrow(.left)
        case kVK_RightArrow: arrow(.right)
        case kVK_UpArrow: arrow(.up)
        case kVK_DownArrow: arrow(.down)
        case kVK_PageUp: adjustFocusedSlider { $0 + 0.1 }
        case kVK_PageDown: adjustFocusedSlider { $0 - 0.1 }
        case kVK_Home: adjustFocusedSlider { _ in 0 }
        case kVK_End: adjustFocusedSlider { _ in Overlay.maximumTransparency }
        default: break
        }
    }

    /// Ends the innermost thing first.
    private func cancel() {
        if let resizing {
            self.resizing = nil
            onResize(resizing.frame)
        } else if state.drag != nil {
            endDrag(isCancelled: true)
            update { $0.pressed = nil }
        } else if state.list != nil {
            update { state in
                state.list = nil
                state.hovered = nil
            }
        } else {
            onClose()
        }
    }

    private func pressInList(_ code: Int) {
        guard let list = state.list else { return }
        let count = list.choices.count
        let current = (0..<count).first { PanelScene.id(entry: $0) == state.hovered }
        switch code {
        case kVK_DownArrow: update { $0.hovered = PanelScene.id(entry: min((current ?? -1) + 1, count - 1)) }
        case kVK_UpArrow: update { $0.hovered = PanelScene.id(entry: max((current ?? count) - 1, 0)) }
        case kVK_Home: update { $0.hovered = PanelScene.id(entry: 0) }
        case kVK_End: update { $0.hovered = PanelScene.id(entry: count - 1) }
        case kVK_Space, kVK_Return, kVK_ANSI_KeypadEnter:
            if let current { perform(.choose(list.choices[current])) }
        case kVK_Tab: cancel()
        default: return
        }
        if let element = item(state.hovered).map(element) { NSAccessibility.post(element: element, notification: .focusedUIElementChanged) }
    }

    /// What the tab key stops at: every item, but only one of each group.
    private var stops: [PanelItem] {
        var groups: Set<String> = []
        let items = items.filter(\.canFocus)
        return items.filter { item in
            guard let group = item.group else { return true }
            let selected = items.first { $0.group == group && $0.isOn } ?? items.first { $0.group == group }
            return selected?.id == item.id && groups.insert(group).inserted
        }
    }

    private func moveFocus(_ step: Int) {
        let stops = stops
        guard !stops.isEmpty else { return }
        let focused = item(state.focused)
        let current = stops.firstIndex { $0.id == focused?.id || ($0.group != nil && $0.group == focused?.group) }
        let index: Int
        if let current {
            // The first key only shows where the focus is.
            index = state.showsFocus ? (current + step + stops.count) % stops.count : current
        } else {
            index = stops.firstIndex { $0.id == PanelScene.id(state.device) } ?? 0
        }
        focus(stops[index])
    }

    private func focus(_ item: PanelItem) {
        update { state in
            state.focused = item.id
            state.showsFocus = true
        }
        scrollIntoView(item)
        updateToolTips()
        NSAccessibility.post(element: element(item), notification: .focusedUIElementChanged)
    }

    /// First in its list and then in the panel.
    private func scrollIntoView(_ item: PanelItem) {
        func distance(_ frame: NSRect, in visible: NSRect) -> CGFloat {
            frame.minY < visible.minY ? frame.minY - visible.minY : max(0, frame.maxY - visible.maxY)
        }
        // Tabs and tools never scroll.
        guard item.clip != .infinite else { return }
        let isInList = item.id == PanelScene.nameField || ["adapter.", "disk.", "fan.", "name.", "hide."].contains { item.id.hasPrefix($0) }
        if isInList, let list = PanelScene.sourceList(state) {
            update { $0.sourceScroll += distance(item.frame, in: list) }
        }
        guard let moved = self.item(item.id) else { return }
        let rest = distance(moved.frame, in: visibleBody)
        update { $0.scroll += rest }
    }

    enum Direction { case left, right, up, down }

    /// The item of a group that an arrow key leads to. In a group with one row, up and down work like left and right.
    static func neighbor(of index: Int, _ direction: Direction, in frames: [NSRect]) -> Int? {
        guard frames.indices.contains(index) else { return nil }
        let frame = frames[index]
        let isBack = direction == .left || direction == .up
        let others = frames.indices.filter { isBack ? frames[$0].midY < frame.midY - 1 : frames[$0].midY > frame.midY + 1 }
        if direction == .up || direction == .down, frames.contains(where: { abs($0.midY - frame.midY) > 1 }) {
            // The closest row, and in it the closest item.
            return others.min { first, second in
                let (a, b) = (frames[first], frames[second])
                let (rowA, rowB) = (abs(a.midY - frame.midY), abs(b.midY - frame.midY))
                return abs(rowA - rowB) > 1 ? rowA < rowB : abs(a.midX - frame.midX) < abs(b.midX - frame.midX)
            }
        }
        let next = index + (isBack ? -1 : 1)
        return frames.indices.contains(next) ? next : nil
    }

    private func arrow(_ direction: Direction) {
        guard state.showsFocus, let focused = item(state.focused) else { return moveFocus(0) }
        if focused.role == .slider {
            return adjustFocusedSlider { $0 + (direction == .right || direction == .up ? 0.01 : -0.01) }
        }
        if focused.role == .popUp, direction == .down, let action = focused.action { return perform(action) }
        guard let group = focused.group else { return }
        let members = items.filter { $0.group == group && $0.canFocus }
        guard let index = members.firstIndex(where: { $0.id == focused.id }), let next = Self.neighbor(of: index, direction, in: members.map(\.frame)) else { return }
        focus(members[next])
        if let action = members[next].action { perform(action) }
    }

    private func adjustFocusedSlider(_ change: (Double) -> Double) {
        guard state.showsFocus, let item = item(state.focused), item.role == .slider, item.isEnabled else { return }
        setTransparency((change(state.transparency) * 100).rounded() / 100)
    }

    // MARK: Tooltips

    private func updateToolTips() {
        guard window != nil else { return }
        let wanted = state.list == nil ? items.compactMap { item in item.help.map { (rect: item.frame.intersection(item.clip), text: $0 as NSString) } }.filter { !$0.rect.isEmpty } : []
        // Setting them again would hide the one that is visible.
        guard wanted.map(\.rect) != toolTips.map(\.rect) || wanted.map(\.text) != toolTips.map(\.text) else { return }
        removeAllToolTips()
        toolTips = wanted
        for tip in wanted { addToolTip(tip.rect, owner: tip.text, userData: nil) }
    }

    // MARK: Accessibility

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .group }
    override func accessibilityLabel() -> String? { "NetMet" }

    override func accessibilityChildren() -> [Any]? {
        let visible = items.filter { state.list == nil || $0.role == .menuItem }
        let ids = Set(visible.map(\.id))
        elements = elements.filter { ids.contains($0.key) }
        return visible.map(element)
    }

    override var accessibilityFocusedUIElement: Any? {
        item(focusedID).map(element) ?? self
    }

    /// What VoiceOver should read.
    fileprivate var focusedID: String? {
        state.renaming != nil ? PanelScene.nameField : state.list == nil ? state.focused : state.hovered
    }

    override func accessibilityHitTest(_ point: NSPoint) -> Any? {
        guard let window else { return self }
        let local = convert(window.convertPoint(fromScreen: point), from: nil)
        let hit = items.last { $0.frame.contains(local) && $0.clip.contains(local) && (state.list == nil || $0.role == .menuItem) }
        return hit.map(element) ?? self
    }

    /// The same one for every item as long as the item is there, so that VoiceOver stays where it is.
    private func element(_ item: PanelItem) -> PanelElement {
        let element = elements[item.id] ?? PanelElement(view: self)
        elements[item.id] = element
        element.show(item)
        return element
    }

    fileprivate func press(_ item: PanelItem) -> Bool {
        guard item.canFocus, item.role != .slider, let action = item.action else { return false }
        perform(action)
        return true
    }

    fileprivate func changeTransparency(by step: Double) -> Bool {
        guard state.isOverlayOn else { return false }
        setTransparency(((state.transparency + step) * 100).rounded() / 100)
        return true
    }
}

/// Tells VoiceOver about one item of the panel.
@MainActor
private final class PanelElement: NSAccessibilityElement {
    private weak var view: PanelView?
    private var item: PanelItem?

    init(view: PanelView) {
        self.view = view
        super.init()
        setAccessibilityParent(view)
    }

    func show(_ item: PanelItem) {
        self.item = item
        let role: NSAccessibility.Role = switch item.role {
        case .tab, .choice: .radioButton
        case .toggle: .checkBox
        case .button: .button
        case .popUp: .popUpButton
        case .slider: .slider
        case .menuItem: .menuItem
        case .text: .staticText
        case .textField: .textField
        case .image: .image
        }
        setAccessibilityRole(role)
        setAccessibilitySubrole(item.role == .toggle ? .switch : item.role == .tab ? .tabButtonSubrole : nil)
        setAccessibilityEnabled(item.isEnabled)
        setAccessibilityIdentifier(item.id)
        switch item.role {
        case .tab:
            // The values of the device are part of the name, because the value tells whether it is selected.
            setAccessibilityLabel([item.label, item.value].compactMap { $0 }.joined(separator: ", "))
            setAccessibilityValue(NSNumber(value: item.isOn))
        case .choice, .toggle:
            setAccessibilityLabel(item.label)
            setAccessibilityValue(NSNumber(value: item.isOn))
        case .text:
            setAccessibilityValue([item.label, item.value].compactMap { $0 }.joined(separator: " "))
        case .button, .menuItem:
            setAccessibilityLabel(item.label)
            setAccessibilityHelp(item.value)
            setAccessibilitySelected(item.isOn)
        case .popUp, .slider, .image, .textField:
            setAccessibilityLabel(item.label)
            setAccessibilityValue(item.value)
        }
    }

    override func accessibilityFrame() -> NSRect {
        guard let view, let window = view.window, let item else { return .zero }
        return window.convertToScreen(view.convert(item.frame.intersection(item.clip), to: nil))
    }

    override func isAccessibilityFocused() -> Bool { item != nil && view?.focusedID == item?.id }

    override func accessibilityPerformPress() -> Bool {
        guard let view, let item else { return false }
        return view.press(item)
    }

    override func accessibilityPerformIncrement() -> Bool {
        item?.role == .slider && view?.changeTransparency(by: 0.05) == true
    }

    override func accessibilityPerformDecrement() -> Bool {
        item?.role == .slider && view?.changeTransparency(by: -0.05) == true
    }
}
