import AppKit

final class SwitcherPanel: NSPanel {
    var onHover: ((Int) -> Void)?, onClick: ((Int) -> Void)?
    private let grid = SwitcherGrid()
    override var canBecomeKey: Bool { true }
    override func performKeyEquivalent(with event: NSEvent) -> Bool { true }
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        (level, collectionBehavior, animationBehavior) = (.popUpMenu, [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle], .none)
        (isOpaque, backgroundColor, hasShadow, hidesOnDeactivate, isReleasedWhenClosed, isMovable) = (false, .clear, false, false, false, false)
        contentView = NSView()
        addCard(grid, to: contentView!)
        grid.onHover = { [weak self] in self?.onHover?($0) }
        grid.onClick = { [weak self] in self?.onClick?($0) }
    }
    func show(_ items: [SwitcherItem], selected: Int) {
        guard let area = Self.mouseScreen()?.visibleFrame else { return }
        let size = grid.load(items, maxWidth: area.width - 2 * Theme.switcherScreenMargin)
        grid.select(selected)
        let margin = Theme.shadowMargin
        setFrame(NSRect(x: (area.midX - size.width / 2).rounded() - margin.left, y: (area.midY - size.height / 2).rounded() - margin.bottom,
                        width: size.width + margin.left + margin.right, height: size.height + margin.top + margin.bottom), display: true)
        alphaValue = 0
        orderFrontRegardless()
        makeKey()
        alphaValue = 1
    }
    func hide() {
        orderOut(nil)
        grid.clear()
    }
    func select(_ index: Int) { grid.select(index) }
    func setPreview(_ image: CGImage, at index: Int) { grid.setPreview(image, at: index) }
    static func mouseScreen() -> NSScreen? { NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main }
}

private final class SwitcherGrid: NSView {
    var onHover: ((Int) -> Void)?, onClick: ((Int) -> Void)?
    private var cards: [SwitcherCard] = [], count = 0, selected: Int?
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        autoresizingMask = [.width, .height]
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { fatalError() }
    func load(_ items: [SwitcherItem], maxWidth: CGFloat) -> NSSize {
        let card = Theme.cardSize, gap = Theme.cardGap, inset = Theme.switcherInset
        let columns = max(1, min(items.count, Int((maxWidth - 2 * inset + gap) / (card.width + gap)))), rows = (items.count + columns - 1) / columns
        while cards.count < items.count { cards.append(SwitcherCard()) }
        for (index, view) in cards.enumerated() {
            guard index < items.count else {
                view.removeFromSuperview()
                continue
            }
            view.frame = NSRect(x: inset + CGFloat(index % columns) * (card.width + gap), y: inset + CGFloat(index / columns) * (card.height + gap), width: card.width, height: card.height)
            view.load(items[index])
            if view.superview == nil { addSubview(view) }
        }
        count = items.count
        return NSSize(width: 2 * inset + CGFloat(columns) * card.width + CGFloat(columns - 1) * gap, height: 2 * inset + CGFloat(rows) * card.height + CGFloat(rows - 1) * gap)
    }
    func select(_ index: Int) {
        if let selected { cards[selected].isSelected = false }
        cards[index].isSelected = true
        selected = index
    }
    func setPreview(_ image: CGImage, at index: Int) { cards[index].setPreview(image) }
    func clear() {
        cards.prefix(count).forEach {
            $0.clear()
            $0.isSelected = false
        }
        (count, selected) = (0, nil)
    }
    override func mouseMoved(with event: NSEvent) { if let index = index(at: event), index != selected { onHover?(index) } }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) { if let index = index(at: event) { onClick?(index) } }
    private func index(at event: NSEvent) -> Int? {
        let point = convert(event.locationInWindow, from: nil)
        return cards.prefix(count).firstIndex { $0.frame.contains(point) }
    }
}

final class SwitcherCard: NSView {
    private let preview = CALayer(), placeholder = CALayer(), icon = CALayer(), title = NSTextField(labelWithString: "")
    var isSelected = false { didSet { if isSelected != oldValue { needsDisplay = true } } }
    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    static func fit(_ size: CGSize, scale: CGFloat = 1) -> CGSize {
        let box = Theme.previewBox, ratio = min(box.width / max(size.width, 1), box.height / max(size.height, 1)) * scale
        return CGSize(width: (size.width * ratio).rounded(), height: (size.height * ratio).rounded())
    }
    init() {
        super.init(frame: NSRect(origin: .zero, size: Theme.cardSize))
        wantsLayer = true
        let pad = Theme.cardPadding, box = Theme.previewBox, iconSize = Theme.labelIconSize, labelY = pad + box.height
        (preview.cornerRadius, preview.cornerCurve, preview.masksToBounds) = (Theme.previewRadius, .continuous, true)
        placeholder.frame = CGRect(x: pad + (box.width - Theme.placeholderIconSize) / 2, y: pad + (box.height - Theme.placeholderIconSize) / 2, width: Theme.placeholderIconSize, height: Theme.placeholderIconSize)
        icon.frame = CGRect(x: pad, y: labelY + (Theme.cardLabelHeight - iconSize) / 2, width: iconSize, height: iconSize)
        [preview, placeholder, icon].forEach { layer?.addSublayer($0) }
        title.frame = NSRect(x: pad + iconSize + Theme.labelGap, y: labelY + (Theme.cardLabelHeight - 17) / 2, width: box.width - iconSize - Theme.labelGap, height: 17)
        addSubview(title)
    }
    required init?(coder: NSCoder) { fatalError() }
    func load(_ item: SwitcherItem) {
        title.attributedStringValue = Theme.text(item.title, Theme.titleFont, Theme.primaryText)
        let size = item.window.map { Self.fit($0.bounds.size) } ?? .zero, box = Theme.previewBox, pad = Theme.cardPadding, image = item.app.icon
        instantly {
            preview.frame = CGRect(x: pad + (box.width - size.width) / 2, y: pad + (box.height - size.height) / 2, width: size.width, height: size.height)
            (preview.contents, placeholder.contents, placeholder.isHidden, icon.contents) = (nil, image, false, image)
        }
    }
    func setPreview(_ image: CGImage) {
        instantly { (preview.contents, placeholder.isHidden) = (image, true) }
    }
    func clear() {
        instantly { (preview.contents, placeholder.contents, icon.contents) = (nil, nil, nil) }
    }
    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        let scale = window?.backingScaleFactor ?? 2
        [preview, placeholder, icon].forEach { $0.contentsScale = scale }
    }
    override func updateLayer() {
        guard let layer else { return }
        (layer.backgroundColor, layer.cornerRadius, layer.cornerCurve) = (isSelected ? Theme.selection.cgColor : nil, Theme.cardRadius, .continuous)
    }
}
