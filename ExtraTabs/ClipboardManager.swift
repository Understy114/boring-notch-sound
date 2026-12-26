import AppKit

@MainActor
final class ClipboardManager: ObservableObject {
    static let shared = ClipboardManager()

    @Published private(set) var store = ClipboardStore()
    @Published private(set) var blocked = false
    /// Whether macOS lets the app press Command-V. Without that, a click only copies.
    @Published private(set) var canPaste = false
    @Published private(set) var used: UUID?

    private let board: NSPasteboard
    private var seen = -1
    private var loop: Task<Void, Never>?
    private var thumbnails: [UUID: NSImage] = [:]
    private var icons: [String: NSImage] = [:]
    private static let kept: [NSPasteboard.PasteboardType] = [.string, .rtf, .html, .URL, .fileURL, .png, .tiff]

    init(board: NSPasteboard = .general) { self.board = board }

    /// macOS has no notice for a changed clipboard. Reading its change number is nearly free.
    func start() {
        guard loop == nil else { return }
        seen = board.changeCount // Leave whatever was copied before the app opened alone.
        loop = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1), tolerance: .milliseconds(500))
                self?.look()
            }
        }
    }

    func look() {
        guard board.changeCount != seen else { return }
        seen = board.changeCount
        if #available(macOS 15.4, *) { blocked = board.accessBehavior == .alwaysDeny }
        guard !blocked, ClipboardStore.mayKeep(types: (board.types ?? []).map(\.rawValue)) else { return }
        let front = NSWorkspace.shared.frontmostApplication
        guard let item = read(app: front?.bundleIdentifier) else { return }
        store.add(item)
        thumbnails = thumbnails.filter { key, _ in store.items.contains { $0.id == key } }
    }

    private func read(app: String?) -> ClipboardItem? {
        var contents: [[String: Data]] = []
        for thing in board.pasteboardItems ?? [] {
            var formats: [String: Data] = [:]
            for type in Self.kept where thing.types.contains(type) {
                // A screenshot often comes as both. The smaller one is enough.
                if type == .tiff, formats[NSPasteboard.PasteboardType.png.rawValue] != nil { continue }
                formats[type.rawValue] = thing.data(forType: type)
            }
            if let raw = formats.removeValue(forKey: "public.tiff") {
                if let png = NSBitmapImageRep(data: raw)?.representation(using: .png, properties: [:]) { formats["public.png"] = png }
            }
            if !formats.isEmpty { contents.append(formats) }
        }
        guard let first = contents.first else { return nil }
        let files = contents.compactMap { $0["public.file-url"].flatMap { URL(dataRepresentation: $0, relativeTo: nil) } }
        if let file = files.first {
            return .init(kind: .files, title: files.count == 1 ? file.lastPathComponent : "\(file.lastPathComponent) and \(files.count - 1) more", app: app, contents: contents)
        }
        if let data = first["public.utf8-plain-text"], let text = String(data: data, encoding: .utf8) {
            let line = text.prefix(300).split(whereSeparator: \.isWhitespace).joined(separator: " ")
            guard !line.isEmpty else { return nil }
            let link = !line.contains(" ") && (line.hasPrefix("https://") || line.hasPrefix("http://"))
            return .init(kind: link ? .link : .text, title: line, app: app, contents: contents)
        }
        if let data = first["public.png"], let image = NSBitmapImageRep(data: data) {
            return .init(kind: .image, title: "Image, \(image.pixelsWide) × \(image.pixelsHigh)", app: app, contents: contents)
        }
        return nil
    }

    /// Puts it back on the clipboard, then pastes it into the app in front. Clicking the notch doesn't take over from that app.
    func use(_ item: ClipboardItem) {
        copy(item)
        used = item.id
        Task {
            if canPaste { canPaste = await XPCHelperClient.shared.paste() }
            try? await Task.sleep(for: .seconds(1.2))
            if used == item.id { used = nil }
            store.moveToTop(item.id)
        }
    }

    func copy(_ item: ClipboardItem) {
        board.clearContents()
        board.writeObjects(item.contents.map { formats in
            let thing = NSPasteboardItem()
            for (type, data) in formats { thing.setData(data, forType: .init(type)) }
            return thing
        })
        seen = board.changeCount
    }

    func remove(_ item: ClipboardItem) { store.remove(item.id); thumbnails[item.id] = nil }
    func clear() { store.clear(); thumbnails = [:] }

    func checkAccess() async {
        if #available(macOS 15.4, *) { blocked = board.accessBehavior == .alwaysDeny }
        canPaste = await XPCHelperClient.shared.isAccessibilityAuthorized()
    }

    func thumbnail(_ item: ClipboardItem) -> NSImage? {
        if let image = thumbnails[item.id] { return image }
        guard item.kind == .image, let data = item.contents.first?["public.png"], let source = CGImageSourceCreateWithData(data as CFData, nil),
              let small = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 80] as CFDictionary) else { return nil }
        let image = NSImage(cgImage: small, size: .zero)
        thumbnails[item.id] = image
        return image
    }

    func icon(_ app: String?) -> NSImage? {
        guard let app else { return nil }
        if let icon = icons[app] { return icon }
        let icon = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app).map { NSWorkspace.shared.icon(forFile: $0.path) }
        icons[app] = icon
        return icon
    }
}
