import AppKit

/// Read-only text view that keeps its text in a centred column.
public final class MarkdownTextView: NSTextView {
    var column = Style() { didSet { layoutColumn(for: frame.width) } }
    var onAppearanceChange: (() -> Void)?
    /// Room either side of the text for code chips, which overhang it; TextKit clips at the container.
    static let bleed: CGFloat = 8
    var onFirstDraw: (() -> Void)?

    public override func setFrameSize(_ size: NSSize) {
        layoutColumn(for: size.width)
        super.setFrameSize(size)
    }

    private func layoutColumn(for width: CGFloat) {
        let side = max(column.padding.left, (width - (column.maxWidth ?? .greatestFiniteMagnitude)) / 2)
        let inset = NSSize(width: max(0, floor(side) - Self.bleed), height: column.padding.top)
        if inset != textContainerInset { textContainerInset = inset }
    }

    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onAppearanceChange?()
    }

    public override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if let f = onFirstDraw { onFirstDraw = nil; f() }
    }

    // The text view would otherwise put its I-beam back over the button.
    public override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if subviews.contains(where: { $0 is NSButton && !$0.isHidden && $0.frame.contains(point) }) {
            NSCursor.pointingHand.set()
        } else {
            super.mouseMoved(with: event)
        }
    }

    public override func keyDown(with event: NSEvent) {
        let plain = event.modifierFlags.intersection([.command, .option, .control]).isEmpty
        guard plain, let scroll = enclosingScrollView else { return super.keyDown(with: event) }
        switch event.charactersIgnoringModifiers {
        case " ": event.modifierFlags.contains(.shift) ? scroll.pageUp(nil) : scroll.pageDown(nil)
        case "j", "\u{F701}": nudge(48)
        case "k", "\u{F700}": nudge(-48)
        case "g", "\u{F729}": scrollToBeginningOfDocument(nil)
        case "G", "\u{F72B}": scrollToEndOfDocument(nil)
        default: super.keyDown(with: event)
        }
    }

    private func nudge(_ dy: CGFloat) {
        guard let clip = enclosingScrollView?.contentView else { return }
        let y = min(max(0, clip.bounds.minY + dy), max(0, frame.height - clip.bounds.height))
        clip.scroll(to: NSPoint(x: 0, y: y))
        enclosingScrollView?.reflectScrolledClipView(clip)
    }
}

/// Renders markdown into a scrolling text view.
public final class MarkdownView: NSScrollView, NSTextViewDelegate {
    public let textView: MarkdownTextView
    public var css = "" { didSet { if css != oldValue { render() } } }
    public var scale: CGFloat = 1 { didSet { if scale != oldValue { render() } } }
    /// When off, images from the web show as a box with a button to load each one.
    public var loadsRemoteImages = false {
        didSet { if loadsRemoteImages, !oldValue { failedImages = []; loadImages() } }
    }
    public var openLink: ((URL) -> Void)?
    public var onRender: ((Style) -> Void)?
    public var onFirstDraw: (() -> Void)? {
        get { textView.onFirstDraw }
        set { textView.onFirstDraw = newValue }
    }

    private var markdown: String?
    private var baseURL: URL?
    private var anchors: [String: Int] = [:]
    private var renderedDark: Bool?
    private static let images: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.totalCostLimit = 256 << 20
        return cache
    }()

    public override init(frame: NSRect) {
        // TextKit 1: its text blocks and tables have no TextKit 2 equivalent.
        let storage = NSTextStorage(), layout = ChipLayoutManager()
        let container = NSTextContainer(size: NSSize(width: frame.width, height: .greatestFiniteMagnitude))
        container.widthTracksTextView = true
        container.lineFragmentPadding = MarkdownTextView.bleed
        layout.delegate = layout
        layout.allowsNonContiguousLayout = true     // lay out what's visible, not the whole file
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        textView = MarkdownTextView(frame: NSRect(origin: .zero, size: frame.size), textContainer: container)
        super.init(frame: frame)

        textView.isEditable = false
        textView.isSelectable = true
        textView.isVerticallyResizable = true
        textView.autoresizingMask = .width
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.linkTextAttributes = [.cursor: NSCursor.pointingHand]  // colours come from the stylesheet
        textView.delegate = self
        textView.onAppearanceChange = { [weak self] in
            guard let self, self.renderedDark != self.isDark else { return }
            self.render()
        }
        hasVerticalScroller = true
        documentView = textView

        contentView.postsBoundsChangedNotifications = true
        textView.postsFrameChangedNotifications = true
        for (name, view) in [(NSView.boundsDidChangeNotification, contentView), (NSView.frameDidChangeNotification, textView)] as [(Notification.Name, NSView)] {
            NotificationCenter.default.addObserver(self, selector: #selector(updateButtons), name: name, object: view)
        }
        layout.onLayout = { [weak self] in self?.scheduleButtons() }
    }
    required init?(coder: NSCoder) { nil }

    private var isDark: Bool { effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }

    public func load(_ markdown: String, baseURL: URL?) {
        guard markdown != self.markdown || baseURL != self.baseURL else { return }
        if baseURL != self.baseURL { lastDrawn = [] }
        self.markdown = markdown
        self.baseURL = baseURL
        render()
    }

    /// Files past this size show their opening first and finish rendering in the background.
    private static let largeFile = 100_000
    private static let previewSize = 30_000
    private var generation = 0
    private var isPartial = false
    private var pendingAnchor: String?

    private func render() {
        guard let markdown else { return }
        generation += 1
        renderedDark = isDark
        let sheet = Stylesheet([baseCSS, css], dark: isDark, scale: scale), baseURL = baseURL
        let drawing = drawing()
        guard markdown.utf8.count > Self.largeFile else {
            isPartial = false
            return show(Renderer.render(markdown, sheet: sheet, baseURL: baseURL, drawing: drawing))
        }
        if textView.textStorage?.length == 0 {
            isPartial = true
            show(Renderer.render(Self.preview(of: markdown), sheet: sheet, baseURL: baseURL, drawing: drawing))
        }
        let current = generation
        // The renderer recurses, and a dispatch queue's 512 KB stack is too small for deeply nested documents.
        let thread = Thread { [weak self] in
            let doc = autoreleasepool { Renderer.render(markdown, sheet: sheet, baseURL: baseURL, drawing: drawing) }
            DispatchQueue.main.async {
                guard let self, self.generation == current else { return }
                self.isPartial = false
                self.show(doc)
                if let anchor = self.pendingAnchor { self.pendingAnchor = nil; self.scroll(toAnchor: anchor) }
            }
        }
        thread.stackSize = 16 << 20
        thread.qualityOfService = .userInitiated
        thread.start()
    }

    /// The first few screens, cut at a paragraph break.
    static func preview(of markdown: String) -> String {
        let utf8 = markdown.utf8
        let end = utf8.index(utf8.startIndex, offsetBy: previewSize, limitedBy: utf8.endIndex) ?? utf8.endIndex
        let head = String(decoding: utf8[..<end], as: UTF8.self)
        return head.range(of: "\n\n", options: .backwards).map { String(head[..<$0.lowerBound]) } ?? head
    }

    private func show(_ doc: RenderedDocument) {
        let top = topLine(), selection = textView.selectedRange()
        let positions = PositionMap(from: textView.string, to: doc.text.string)
        anchors = doc.anchors
        let background = doc.body.background ?? .textBackgroundColor
        textView.backgroundColor = background
        backgroundColor = background
        textView.column = doc.body
        // Replacing text in place takes AppKit quadratic time in the number of attribute runs. Emptying it first doesn't.
        textView.textStorage?.setAttributedString(NSAttributedString())
        textView.textStorage?.setAttributedString(doc.text)
        loadImages()        // first, as cached images affect where things sit
        let start = positions.map(selection.location)
        let end = selection.length > 0 ? positions.map(NSMaxRange(selection)) : start
        textView.setSelectedRange(NSRange(location: start, length: max(0, end - start)))
        if let top { scroll(toCharacter: positions.map(top.character), margin: -top.offset) }
        scheduleButtons()
        drawDiagrams(doc.diagrams)
        onRender?(doc.body)
    }

    // MARK: Buttons

    private var copyButtons: [CopyButton] = []
    private var imageButtons: [ImageButton] = []
    private var buttonsScheduled = false
    private var showsButtons = true

    private func scheduleButtons() {
        guard !buttonsScheduled else { return }
        buttonsScheduled = true
        DispatchQueue.main.async { [weak self] in
            self?.buttonsScheduled = false
            self?.updateButtons()
        }
    }

    /// Places a button on each code block and image placeholder in view, reusing them as they scroll past.
    @objc private func updateButtons() {
        guard showsButtons, let storage = textView.textStorage, let layout = textView.layoutManager,
              let container = textView.textContainer else { return }
        let origin = textView.textContainerOrigin
        let visible = contentView.bounds.offsetBy(dx: -origin.x, dy: -origin.y)
        let characters = layout.characterRange(forGlyphRange: layout.glyphRange(forBoundingRect: visible, in: container), actualGlyphRange: nil)

        var placed: [(CodeBlock, NSPoint)] = []
        storage.enumerateAttribute(.codeBlock, in: characters) { value, range, _ in
            guard let code = value as? CodeBlock else { return }
            var whole = NSRange()
            storage.attribute(.codeBlock, at: range.location, longestEffectiveRange: &whole, in: NSRange(location: 0, length: storage.length))
            var frame = layout.boundsRect(for: code.block, glyphRange: layout.glyphRange(forCharacterRange: whole, actualCharacterRange: nil))
            guard frame.width > 0 else { return }
            let top = code.block.width(for: .margin, edge: .minY)
            frame.origin.y += top
            frame.size.height -= top
            // Centred on one-line blocks, tucked into the corner of taller ones.
            let inset = min(8, max(0, (frame.height - CopyButton.side) / 2))
            placed.append((code, NSPoint(x: origin.x + frame.maxX - CopyButton.side - 8, y: origin.y + frame.minY + inset)))
        }

        // Keep each block on the button it already has, so a tick survives scrolling.
        var spare = copyButtons.filter { button in !placed.contains { $0.0 === button.codeBlock } }
        for (code, point) in placed {
            let button = copyButtons.first { $0.codeBlock === code } ?? spare.popLast() ?? {
                let new = CopyButton()
                copyButtons.append(new)
                textView.addSubview(new)
                return new
            }()
            button.show(code)
            button.setFrameOrigin(point)
            button.isHidden = false
        }
        spare.forEach { $0.isHidden = true }

        updateImageButtons(in: characters, storage, layout, origin)
    }

    private func updateImageButtons(in characters: NSRange, _ storage: NSTextStorage, _ layout: NSLayoutManager, _ origin: NSPoint) {
        var placed: [(ImageAttachment, NSRect)] = []
        storage.enumerateAttribute(.attachment, in: characters) { value, range, _ in
            guard let attachment = value as? ImageAttachment, attachment.placeholder != nil else { return }
            let glyph = layout.glyphIndexForCharacter(at: range.location)
            let line = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            let baseline = layout.location(forGlyphAt: glyph), size = layout.attachmentSize(forGlyphAt: glyph)
            guard size.width > 0, size.height > 0 else { return }
            placed.append((attachment, NSRect(x: origin.x + line.minX + baseline.x, y: origin.y + line.minY + baseline.y - size.height,
                                              width: size.width, height: size.height)))
        }
        var spare = imageButtons.filter { button in !placed.contains { $0.0 === button.attachment } }
        for (attachment, frame) in placed {
            let button = imageButtons.first { $0.attachment === attachment } ?? spare.popLast() ?? {
                let new = ImageButton { [weak self] in self?.loadImage($0) }
                imageButtons.append(new)
                textView.addSubview(new)
                return new
            }()
            button.show(attachment)
            button.frame = frame
            button.isHidden = false
        }
        spare.forEach { $0.isHidden = true }
    }

    // MARK: Scrolling

    /// The first line in view and how far it's scrolled past, or nil at the top of the document.
    private func topLine() -> (character: Int, offset: CGFloat)? {
        guard contentView.bounds.minY > 0, let layout = textView.layoutManager, let container = textView.textContainer,
              layout.numberOfGlyphs > 0 else { return nil }
        let origin = textView.textContainerOrigin
        let point = NSPoint(x: 0, y: contentView.bounds.minY - origin.y)
        let glyph = layout.glyphIndex(for: point, in: container)
        let line = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        return (layout.characterIndexForGlyph(at: glyph), min(line.height, point.y - line.minY))
    }

    private func scroll(toCharacter index: Int, margin: CGFloat = 0) {
        guard let layout = textView.layoutManager, let length = textView.textStorage?.length, length > 0 else { return }
        layout.ensureLayout(forCharacterRange: NSRange(location: 0, length: min(index + 1, length)))
        let glyph = layout.glyphIndexForCharacter(at: min(index, length - 1))
        let rect = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        textView.scroll(NSPoint(x: 0, y: max(0, rect.minY + textView.textContainerOrigin.y - margin)))
    }

    public func scroll(toAnchor name: String) {
        guard let index = anchors[name.removingPercentEncoding?.lowercased() ?? name] else {
            if isPartial { pendingAnchor = name }
            return
        }
        scroll(toCharacter: index, margin: 12)
    }

    // MARK: Links

    public func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
        if let diagram = link as? DiagramAttachment { DiagramWindow.show(diagram, over: window); return true }
        guard let href = link as? String else { return false }
        if href.hasPrefix("#") { scroll(toAnchor: String(href.dropFirst())) }
        else if let url = Renderer.resolve(href, baseURL) { openLink?(url) }
        return true
    }

    // MARK: Images

    private var approvedImages: Set<URL> = []       // remote ones the reader asked for
    private var failedImages: Set<String> = []      // remote ones not to retry on every render
    private var waitingImages: [String: [ImageAttachment]] = [:]

    private func loadImages() {
        guard let storage = textView.textStorage else { return }
        storage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            guard let attachment = value as? ImageAttachment else { return }
            attachment.location = range.location
            load(attachment)
        }
    }

    /// Loads a remote image the reader clicked, wherever it appears in the document.
    private func loadImage(_ clicked: ImageAttachment) {
        approvedImages.insert(clicked.url)
        failedImages.remove(Self.cacheKey(clicked.url))
        loadImages()
    }

    private static func cacheKey(_ url: URL) -> String {
        guard url.isFileURL, let date = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date else {
            return url.absoluteString
        }
        return "\(url.absoluteString)@\(date.timeIntervalSince1970)"
    }

    private func load(_ attachment: ImageAttachment) {
        let url = attachment.url, key = Self.cacheKey(url)
        if let cached = Self.images.object(forKey: key as NSString) {
            if attachment.image !== cached { show(cached, in: attachment) }
            return
        }
        if !url.isFileURL {
            guard loadsRemoteImages || approvedImages.contains(url) else { return show(.blocked, in: attachment) }
            guard !failedImages.contains(key) else { return show(.failed, in: attachment) }
            if attachment.placeholder != nil || approvedImages.contains(url) { show(.loading, in: attachment) }
        }
        if let waiting = waitingImages[key] {
            if !waiting.contains(where: { $0 === attachment }) { waitingImages[key]?.append(attachment) }
            return
        }
        waitingImages[key] = [attachment]
        ImageLoader.load(url) { [weak self] image in
            if let image {
                let cost = image.representations.map { $0.pixelsWide * $0.pixelsHigh * 4 }.max() ?? 0
                Self.images.setObject(image, forKey: key as NSString, cost: cost)
            }
            guard let self else { return }
            let waiting = self.waitingImages.removeValue(forKey: key) ?? []
            if image == nil, !url.isFileURL { self.failedImages.insert(key) }
            for attachment in waiting {
                if let image { self.show(image, in: attachment) }
                else if !url.isFileURL { self.show(.failed, in: attachment) }
            }
        }
    }

    private func show(_ image: NSImage, in attachment: ImageAttachment) {
        attachment.placeholder = nil
        attachment.image = image
        refresh(attachment)
    }

    private func show(_ placeholder: ImageAttachment.Placeholder, in attachment: ImageAttachment) {
        guard attachment.placeholder != placeholder else { return }
        let resized = attachment.placeholder == nil
        attachment.placeholder = placeholder
        if resized { refresh(attachment) }
        scheduleButtons()
    }

    private func refresh(_ attachment: ImageAttachment) {
        guard let storage = textView.textStorage, let layout = textView.layoutManager, attachment.location < storage.length,
              storage.attribute(.attachment, at: attachment.location, effectiveRange: nil) as? ImageAttachment === attachment else { return }
        let range = NSRange(location: attachment.location, length: 1)
        layout.invalidateLayout(forCharacterRange: range, actualCharacterRange: nil)
        layout.invalidateDisplay(forCharacterRange: range)
        scheduleButtons()
    }

    // MARK: Diagrams

    private final class DiagramKey: NSObject {
        let diagram: Diagram
        init(_ diagram: Diagram) { self.diagram = diagram }
        override var hash: Int { diagram.hashValue }
        override func isEqual(_ other: Any?) -> Bool { (other as? DiagramKey)?.diagram == diagram }
    }
    /// Recently drawn ones, for going back to a file or appearance.
    private static let drawings: NSCache<DiagramKey, NSImage> = {
        let cache = NSCache<DiagramKey, NSImage>()
        cache.totalCostLimit = 128 << 20
        return cache
    }()
    /// What one document may have drawn; the rest stay as source.
    private static let maxDiagrams = 100, maxDiagramPixels = 100_000_000

    private var diagrams: [Diagram: NSImage] = [:]      // the ones in this document
    private var lastDrawn: [(diagram: Diagram, image: NSImage)?] = []     // by position, to stand in for edited ones
    private var failedDiagrams: Set<Diagram> = []
    private var waitingDiagrams: Set<Diagram> = []
    private var wantedDiagrams: Set<Diagram> = []
    private var diagramRender: DispatchWorkItem?

    private static func pixels(_ image: NSImage) -> Int { image.representations.map { $0.pixelsWide * $0.pixelsHigh }.max() ?? 0 }

    /// Decides what each diagram shows as. Used off the main thread, so works from a snapshot.
    private func drawing() -> (Diagram, Int) -> Drawing {
        { [diagrams, failedDiagrams, lastDrawn] diagram, index in
            if let image = diagrams[diagram] ?? Self.drawings.object(forKey: DiagramKey(diagram)) { return .image(image) }
            guard index < Self.maxDiagrams, !failedDiagrams.contains(diagram) else { return .source }
            guard index < lastDrawn.count, let last = lastDrawn[index] else { return .pending(Drawing.blank()) }
            // In another theme's colours it would clash, but its size still keeps the page from jumping.
            return .pending(last.diagram.theme == diagram.theme ? last.image : Drawing.blank(last.image.size))
        }
    }

    private func drawDiagrams(_ all: [Diagram]) {
        guard showsButtons else { return }      // printing draws its own
        wantedDiagrams = Set(all.prefix(Self.maxDiagrams))
        failedDiagrams.formIntersection(wantedDiagrams)
        for diagram in wantedDiagrams where diagrams[diagram] == nil { diagrams[diagram] = Self.drawings.object(forKey: DiagramKey(diagram)) }
        diagrams = diagrams.filter { wantedDiagrams.contains($0.key) }
        lastDrawn = all.prefix(Self.maxDiagrams).enumerated().map { index, diagram in
            if let image = diagrams[diagram] { return (diagram, image) }
            return index < lastDrawn.count ? lastDrawn[index] : nil
        }
        for diagram in all where wantedDiagrams.contains(diagram) && diagrams[diagram] == nil
            && !failedDiagrams.contains(diagram) && waitingDiagrams.insert(diagram).inserted {
            DiagramLoader.load(diagram, wanted: { [weak self] in self?.canDraw(diagram) ?? false }) { [weak self] image in
                self?.finish(diagram, image)
            }
        }
    }

    private func canDraw(_ diagram: Diagram) -> Bool {
        wantedDiagrams.contains(diagram) && diagrams.values.reduce(0) { $0 + Self.pixels($1) } < Self.maxDiagramPixels
    }

    private func finish(_ diagram: Diagram, _ image: NSImage?) {
        waitingDiagrams.remove(diagram)
        if let image {
            Self.drawings.setObject(image, forKey: DiagramKey(diagram), cost: Self.pixels(image) * 4)
            guard wantedDiagrams.contains(diagram) else { return }
            diagrams[diagram] = image
        } else {
            guard wantedDiagrams.contains(diagram) else { return }
            failedDiagrams.insert(diagram)
        }
        // Rendering again puts the images, or the source of failures, in place.
        // Do it once for diagrams that finish close together.
        guard diagramRender == nil else { return }
        let item = DispatchWorkItem { [weak self] in self?.diagramRender = nil; self?.render() }
        diagramRender = item
        DispatchQueue.main.asyncAfter(deadline: .now() + (waitingDiagrams.isEmpty ? 0 : 0.15), execute: item)
    }

    /// Draws the document's diagrams for paper. Only ones already shown on screen, so this can't stall for long.
    private func drawings(for page: RenderedDocument) -> [Diagram: NSImage] {
        let shown = Set(diagrams.keys.map(\.source))
        let needed = Array(Set(page.diagrams.filter { shown.contains($0.source) }))
        var images = [NSImage?](repeating: nil, count: needed.count)
        images.withUnsafeMutableBufferPointer { buffer in
            nonisolated(unsafe) let buffer = buffer
            DispatchQueue.concurrentPerform(iterations: needed.count) { buffer[$0] = DiagramLoader.draw(needed[$0]) }
        }
        return Dictionary(uniqueKeysWithValues: zip(needed, images).compactMap { key, image in image.map { (key, $0) } })
    }

    // MARK: Printing

    /// Always prints the light palette, sized to the paper.
    public func printOperation() -> NSPrintOperation {
        let info = NSPrintInfo.shared.copy() as! NSPrintInfo
        info.horizontalPagination = .fit
        info.isVerticallyCentered = false
        let width = info.paperSize.width - info.leftMargin - info.rightMargin
        let page = MarkdownView(frame: NSRect(x: 0, y: 0, width: width, height: 100))
        page.showsButtons = false
        page.appearance = NSAppearance(named: .aqua)
        page.css = css + "\nbody { padding: 0; max-width: none; font-size: 11px; background: #fff; }"
        let sheet = Stylesheet([baseCSS, page.css], dark: false)
        var document = Renderer.render(markdown ?? "", sheet: sheet, baseURL: baseURL)
        let drawings = drawings(for: document)
        if !drawings.isEmpty { document = Renderer.render(markdown ?? "", sheet: sheet, baseURL: baseURL) { diagram, _ in drawings[diagram].map { .image($0) } ?? .source } }
        page.show(document)
        page.textView.drawsBackground = false
        let view = page.textView
        view.layoutManager?.ensureLayout(for: view.textContainer!)
        view.sizeToFit()
        let operation = NSPrintOperation(view: view, printInfo: info)
        objc_setAssociatedObject(operation, &Self.pageKey, page, .OBJC_ASSOCIATION_RETAIN)
        return operation
    }
    private static var pageKey = 0
}
