import AppKit
import UniformTypeIdentifiers

enum TrayKind { case file, text, image, link }

struct TrayItem: Identifiable {
    let id = UUID()
    let name: String          // what the tray shows
    let url: URL              // the stashed file (always a real file)
    let icon: NSImage
    let kind: TrayKind
    var text: String? = nil
    var linkURL: URL? = nil
    let added = Date()
}

final class TrayStore: ObservableObject {
    static let shared = TrayStore()
    @Published var items: [TrayItem] = []
    @Published var busy: Set<UUID> = []
    /// Set by AppDelegate so we can tell if a drag ended outside the tray.
    var panelFrame: () -> NSRect? = { nil }

    let root: URL
    private var sweepTimer: Timer?
    /// Throw-away copies handed out for drags and AirDrop; deleted after a while so they don't pile up.
    private var handedOut: [(folder: URL, date: Date)] = []

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        root = base.appendingPathComponent("ShakeDock/Tray", isDirectory: true)
        try? FileManager.default.removeItem(at: root)   // tray is temporary: start clean each launch
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        let t = Timer(timeInterval: 30, repeats: true) { [weak self] _ in self?.sweep() }
        RunLoop.main.add(t, forMode: .common)
        sweepTimer = t
    }

    // MARK: Stashing

    func newStash(named name: String) -> URL {
        let folder = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var safe = name.replacingOccurrences(of: "/", with: "-")
        if safe.isEmpty || safe == "." || safe == ".." { safe = "Item" }
        return folder.appendingPathComponent(safe)
    }

    private static let stampFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return f
    }()

    private func stamp() -> String { TrayStore.stampFormatter.string(from: Date()) }

    func add(_ source: URL) { stash(file: source, showInTray: true) { _ in } }

    /// Copies a file into the tray folder off the main thread, so a multi-gigabyte drop doesn't freeze ShakeDock.
    private func stash(file original: URL, showInTray: Bool, completion: @escaping (URL?) -> Void) {
        // some apps hand over "file reference" URLs; turn those into the real path first
        let src = (original as NSURL).filePathURL ?? original
        let dest = newStash(named: src.lastPathComponent)
        DispatchQueue.global(qos: .userInitiated).async {
            let ok = (try? FileManager.default.copyItem(at: src, to: dest)) != nil
            DispatchQueue.main.async {
                guard ok else {
                    try? FileManager.default.removeItem(at: dest.deletingLastPathComponent())
                    completion(nil)
                    return
                }
                if showInTray {
                    self.items.append(TrayItem(name: src.lastPathComponent, url: dest,
                                               icon: NSWorkspace.shared.icon(forFile: dest.path), kind: .file))
                }
                completion(dest)
            }
        }
    }

    private func stash(image: NSImage, showInTray: Bool) -> URL? {
        guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { return nil }
        let name = "Image \(stamp()).png"
        let dest = newStash(named: name)
        do { try png.write(to: dest) } catch { return nil }
        if showInTray { items.append(TrayItem(name: name, url: dest, icon: image, kind: .image)) }
        return dest
    }

    private func stash(text: String, showInTray: Bool, suggestedName: String? = nil) -> URL? {
        var fileName = "Text \(stamp()).txt"
        var namedFile = false
        if let s = suggestedName, !s.isEmpty, !(s as NSString).pathExtension.isEmpty {
            fileName = s.replacingOccurrences(of: "/", with: "-")
            namedFile = true
        }
        let dest = newStash(named: fileName)
        do { try text.write(to: dest, atomically: true, encoding: .utf8) } catch { return nil }
        if namedFile {
            if showInTray {
                items.append(TrayItem(name: fileName, url: dest,
                                      icon: NSWorkspace.shared.icon(forFile: dest.path), kind: .file))
            }
            return dest
        }
        if showInTray {
            let oneLine = text.replacingOccurrences(of: "\n", with: " ")
            let title = oneLine.count > 40 ? String(oneLine.prefix(40)) + "…" : oneLine
            items.append(TrayItem(name: title, url: dest,
                                  icon: NSImage(systemSymbolName: "text.alignleft", accessibilityDescription: nil) ?? NSImage(),
                                  kind: .text, text: text))
        }
        return dest
    }

    private func stash(link: URL, showInTray: Bool) -> URL? {
        guard let xmlData = try? PropertyListSerialization.data(fromPropertyList: ["URL": link.absoluteString],
                                                                format: .xml, options: 0) else { return nil }
        let dest = newStash(named: "Link \(stamp()).webloc")
        do { try xmlData.write(to: dest, options: .atomic) } catch { return nil }
        if showInTray {
            items.append(TrayItem(name: link.absoluteString, url: dest,
                                  icon: NSImage(systemSymbolName: "link", accessibilityDescription: nil) ?? NSImage(),
                                  kind: .link, linkURL: link))
        }
        return dest
    }

    /// Takes whatever was dropped (files, images, links, text) and stashes it as real files.
    func ingest(_ providers: [NSItemProvider], showInTray: Bool, completion: @escaping ([URL]) -> Void) {
        var out: [URL] = []
        let group = DispatchGroup()

        for p in providers {
            if p.hasItemConformingToTypeIdentifier("public.file-url") {
                group.enter()
                p.loadItem(forTypeIdentifier: "public.file-url", options: nil) { item, _ in
                    var src: URL?
                    if let data = item as? Data { src = URL(dataRepresentation: data, relativeTo: nil) }
                    else if let u = item as? URL { src = u }
                    DispatchQueue.main.async {
                        guard let src = src else { group.leave(); return }
                        self.stash(file: src, showInTray: showInTray) { u in
                            if let u = u { out.append(u) }
                            group.leave()
                        }
                    }
                }
            } else if let typeID = fileTypeID(for: p) {
                // Keep the original bytes and name (a JPEG stays a JPEG, a PDF stays a PDF)
                group.enter()
                p.loadFileRepresentation(forTypeIdentifier: typeID) { url, _ in
                    // the file is only valid inside this handler, so copy it right now
                    var staged: URL?
                    if let url = url {
                        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                        try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
                        var name = url.lastPathComponent
                        if let suggested = p.suggestedName, !suggested.isEmpty {
                            let ext = url.pathExtension.isEmpty
                                ? (UTType(typeID)?.preferredFilenameExtension ?? "") : url.pathExtension
                            let hasExt = !ext.isEmpty
                                && (suggested as NSString).pathExtension.lowercased() == ext.lowercased()
                            name = (hasExt || ext.isEmpty) ? suggested : suggested + "." + ext
                        }
                        name = name.replacingOccurrences(of: "/", with: "-")
                        let dest = tmp.appendingPathComponent(name)
                        if (try? FileManager.default.copyItem(at: url, to: dest)) != nil { staged = dest }
                    }
                    DispatchQueue.main.async {
                        guard let staged = staged else { group.leave(); return }
                        self.stash(file: staged, showInTray: showInTray) { u in
                            if let u = u { out.append(u) }
                            try? FileManager.default.removeItem(at: staged.deletingLastPathComponent())
                            group.leave()
                        }
                    }
                }
            } else if p.canLoadObject(ofClass: NSImage.self) {
                group.enter()
                _ = p.loadObject(ofClass: NSImage.self) { obj, _ in
                    DispatchQueue.main.async {
                        if let img = obj as? NSImage, let u = self.stash(image: img, showInTray: showInTray) { out.append(u) }
                        group.leave()
                    }
                }
            } else if p.hasItemConformingToTypeIdentifier("public.url") {
                group.enter()
                _ = p.loadObject(ofClass: NSURL.self) { obj, _ in
                    DispatchQueue.main.async {
                        if let n = obj as? NSURL, let u = self.stash(link: n as URL, showInTray: showInTray) { out.append(u) }
                        group.leave()
                    }
                }
            } else if p.canLoadObject(ofClass: NSString.self) {
                group.enter()
                _ = p.loadObject(ofClass: NSString.self) { obj, _ in
                    DispatchQueue.main.async {
                        if let s = obj as? NSString, let u = self.stash(text: s as String, showInTray: showInTray, suggestedName: p.suggestedName) { out.append(u) }
                        group.leave()
                    }
                }
            }
        }
        group.notify(queue: .main) { completion(out) }
    }

    /// The type to read a dropped item in: its own format, not a converted copy.
    private func fileTypeID(for p: NSItemProvider) -> String? {
        var candidates: [String] = []
        for id in p.registeredTypeIdentifiers {
            guard let t = UTType(id) else { continue }
            if t.conforms(to: .url) || t.conforms(to: .fileURL) { continue }
            if t.conforms(to: .text) {
                // plain and rich text become a text item; specific kinds (source code, scripts, JSON...) stay files
                let isCode = t.conforms(to: .sourceCode) || t.conforms(to: .script) || t.conforms(to: .json)
                    || t.conforms(to: .xml) || t.conforms(to: .yaml) || t.conforms(to: .commaSeparatedText)
                if !isCode { continue }
            }
            if t.conforms(to: .image) || t.conforms(to: .audiovisualContent) || t.conforms(to: .pdf)
                || t.conforms(to: .archive) || t.conforms(to: .data) {
                candidates.append(id)
            }
        }
        // prefer the original over a TIFF copy that the system often adds
        return candidates.first { $0 != "public.tiff" } ?? candidates.first
    }

    // MARK: Removing

    /// Removes from the tray and deletes the stashed copy. The original is never touched.
    func remove(_ item: TrayItem, deleteAfter delay: TimeInterval = 0) {
        items.removeAll { $0.id == item.id }
        let folder = item.url.deletingLastPathComponent()
        if delay == 0 {
            try? FileManager.default.removeItem(at: folder)
        } else {
            DispatchQueue.global().asyncAfter(deadline: .now() + delay) {
                try? FileManager.default.removeItem(at: folder)
            }
        }
    }

    func clear() {
        items.forEach { remove($0) }
        // also remove the temporary copies that were handed out when dragging items out
        try? FileManager.default.removeItem(at: root)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    private func sweep() {
        // drop the temporary copies that were handed out for drags and AirDrop
        let old = Date().addingTimeInterval(-30 * 60)
        for h in handedOut where h.date < old { try? FileManager.default.removeItem(at: h.folder) }
        handedOut.removeAll { $0.date < old }

        let m = AppState.shared.trayAutoClearMinutes
        guard m > 0, !items.isEmpty else { return }
        let cutoff = Date().addingTimeInterval(-Double(m) * 60)
        items.filter { $0.added < cutoff }.forEach { remove($0) }
    }

    // MARK: Dragging out

    func provider(for item: TrayItem) -> NSItemProvider {
        switch item.kind {
        case .text:
            return NSItemProvider(object: (item.text ?? "") as NSString)
        case .link:
            if let u = item.linkURL { return NSItemProvider(object: u as NSURL) }
        default:
            break
        }
        // Hand out a fresh copy under the exact original name, so the name and format never change
        // and the tray's own copy stays safe even if the drop moves the file.
        let copy = newStash(named: item.url.lastPathComponent)
        if (try? FileManager.default.copyItem(at: item.url, to: copy)) != nil {
            handedOut.append((copy.deletingLastPathComponent(), Date()))
            return NSItemProvider(object: copy as NSURL)
        }
        return NSItemProvider(object: item.url as NSURL)
    }

    /// What to put on the drag pasteboard: the real file (a fresh copy under the same name), or the text/link itself.
    func pasteboardWriter(for item: TrayItem) -> NSPasteboardWriting {
        switch item.kind {
        case .text: return (item.text ?? "") as NSString
        case .link: if let u = item.linkURL { return u as NSURL }
        default: break
        }
        let copy = newStash(named: item.url.lastPathComponent)
        if (try? FileManager.default.copyItem(at: item.url, to: copy)) != nil {
            handedOut.append((copy.deletingLastPathComponent(), Date()))
            return copy as NSURL
        }
        return item.url as NSURL
    }

    /// Called when a drag out of the tray finishes. If it was accepted somewhere else, the item leaves the tray.
    func dragEnded(_ item: TrayItem, at point: NSPoint, operation: NSDragOperation) {
        guard AppState.shared.removeAfterDragOut, operation != [] else { return }
        let inside = panelFrame()?.contains(point) ?? false
        if !inside { remove(item, deleteAfter: 60) }
    }

    // MARK: Sharing

    func shareables(_ list: [TrayItem]) -> [Any] {
        list.map { item -> Any in
            switch item.kind {
            case .text: return item.text ?? ""
            case .link: return item.linkURL ?? item.url
            default: return item.url
            }
        }
    }

    func share(_ service: NSSharingService.Name, _ items: [Any]) {
        guard !items.isEmpty else { return }
        NSApp.activate(ignoringOtherApps: true)
        NSSharingService(named: service)?.perform(withItems: items)
    }

    func airDrop(_ urls: [URL]) {
        // copies made only for AirDrop (not shown in the tray) are cleaned up by the sweep later
        for u in urls where !items.contains(where: { $0.url == u }) {
            handedOut.append((u.deletingLastPathComponent(), Date()))
        }
        share(.sendViaAirDrop, urls)
    }

    // MARK: Converting

    func convert(_ item: TrayItem, using option: ConvertOption) {
        busy.insert(item.id)
        let outDir = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let work = {
            do {
                let out = try option.run(item.url, outDir)
                DispatchQueue.main.async {
                    self.busy.remove(item.id)
                    self.items.append(TrayItem(name: out.lastPathComponent, url: out,
                                               icon: NSWorkspace.shared.icon(forFile: out.path), kind: .file))
                }
            } catch {
                DispatchQueue.main.async {
                    self.busy.remove(item.id)
                    NSSound.beep()
                    ToastCenter.shared.show(title: "Conversion failed",
                                            subtitle: error.localizedDescription,
                                            symbol: "exclamationmark.triangle.fill", duration: 5)
                }
            }
        }
        if option.mainThread {
            DispatchQueue.main.async(execute: work)
        } else {
            DispatchQueue.global(qos: .userInitiated).async(execute: work)
        }
    }
}
