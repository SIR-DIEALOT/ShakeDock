import AppKit
import PDFKit

struct ConvertOption: Identifiable {
    let id = UUID()
    let title: String
    var mainThread = false
    let run: (URL, URL) throws -> URL      // (input file, empty output folder) -> output file or folder
}

struct ConvertError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// Conversions use tools that ship with macOS: sips (images), textutil (documents),
/// afconvert (audio), avconvert (video), PDFKit (PDF), ditto/tar (archives).
enum Converter {
    static let images: Set<String> = ["png", "jpg", "jpeg", "heic", "heif", "tif", "tiff", "gif", "bmp", "webp"]
    static let docs: Set<String> = ["txt", "rtf", "rtfd", "html", "htm", "doc", "docx", "odt", "webarchive", "wordml"]
    static let audio: Set<String> = ["mp3", "m4a", "aac", "wav", "aif", "aiff", "flac", "caf"]
    static let video: Set<String> = ["mov", "mp4", "m4v"]

    private static func norm(_ ext: String) -> String {
        switch ext {
        case "jpeg": return "jpg"
        case "tif": return "tiff"
        case "htm": return "html"
        case "aif": return "aiff"
        default: return ext
        }
    }

    static func options(for url: URL) -> [ConvertOption] {
        let ext = norm(url.pathExtension.lowercased())
        var o: [ConvertOption] = []

        if images.contains(ext) {
            let targets = [("PNG", "png", "png"), ("JPG", "jpeg", "jpg"), ("HEIC", "heic", "heic"),
                           ("TIFF", "tiff", "tiff"), ("GIF", "gif", "gif"), ("BMP", "bmp", "bmp"), ("PDF", "pdf", "pdf")]
            for (title, fmt, newExt) in targets where newExt != ext {
                o.append(ConvertOption(title: "Image → \(title)") { src, dir in
                    try sips(src, dir, format: fmt, ext: newExt)
                })
            }
        }

        if docs.contains(ext) {
            for fmt in ["txt", "rtf", "html", "docx", "doc", "odt"] where fmt != ext {
                o.append(ConvertOption(title: "Document → \(fmt.uppercased())") { src, dir in
                    try textutil(src, dir, to: fmt)
                })
            }
            o.append(ConvertOption(title: "Document → PDF", mainThread: true) { src, dir in
                try docToPDF(src, dir)
            })
        }

        if ext == "pdf" {
            o.append(ConvertOption(title: "PDF → PNG pages") { src, dir in try pdfPages(src, dir, png: true) })
            o.append(ConvertOption(title: "PDF → JPG pages") { src, dir in try pdfPages(src, dir, png: false) })
            o.append(ConvertOption(title: "PDF → Text") { src, dir in try pdfText(src, dir) })
        }

        if audio.contains(ext) {
            let targets: [(String, String, [String])] = [
                ("M4A (AAC)", "m4a", ["-f", "m4af", "-d", "aac"]),
                ("WAV", "wav", ["-f", "WAVE", "-d", "LEI16"]),
                ("AIFF", "aiff", ["-f", "AIFF", "-d", "BEI16"]),
                ("FLAC", "flac", ["-f", "flac", "-d", "flac"]),
                ("CAF", "caf", ["-f", "caff", "-d", "LEI16"])
            ]
            for (title, newExt, args) in targets where newExt != ext {
                o.append(ConvertOption(title: "Audio → \(title)") { src, dir in
                    let out = dir.appendingPathComponent(src.deletingPathExtension().lastPathComponent + "." + newExt)
                    try exec("/usr/bin/afconvert", args + [src.path, out.path])
                    return out
                })
            }
        }

        if video.contains(ext) {
            let targets = [("MP4 1080p", "Preset1920x1080", "mp4"), ("MP4 720p", "Preset1280x720", "mp4"),
                           ("Audio only (M4A)", "PresetAppleM4A", "m4a")]
            for (title, preset, newExt) in targets {
                o.append(ConvertOption(title: "Video → \(title)") { src, dir in
                    let out = dir.appendingPathComponent(src.deletingPathExtension().lastPathComponent + "." + newExt)
                    try exec("/usr/bin/avconvert", ["--preset", preset, "--source", src.path, "--output", out.path])
                    return out
                })
            }
        }

        // Archives (any file or folder)
        if ext == "zip" {
            o.append(ConvertOption(title: "Unzip") { src, dir in
                let folder = dir.appendingPathComponent(src.deletingPathExtension().lastPathComponent, isDirectory: true)
                try exec("/usr/bin/ditto", ["-x", "-k", src.path, folder.path])
                return folder
            })
        } else {
            o.append(ConvertOption(title: "Compress → ZIP") { src, dir in
                let out = dir.appendingPathComponent(src.deletingPathExtension().lastPathComponent + ".zip")
                try exec("/usr/bin/ditto", ["-c", "-k", "--sequesterRsrc", "--keepParent", src.path, out.path])
                return out
            })
            o.append(ConvertOption(title: "Compress → tar.gz") { src, dir in
                let out = dir.appendingPathComponent(src.lastPathComponent + ".tar.gz")
                try exec("/usr/bin/tar", ["-czf", out.path, "-C", src.deletingLastPathComponent().path, src.lastPathComponent])
                return out
            })
        }
        return o
    }

    // MARK: Implementations

    private static func exec(_ path: String, _ args: [String], timeout: TimeInterval = 120) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        // stderr goes to a temp file: a pipe that nobody drains would stall the tool after 64 KB
        let errURL = FileManager.default.temporaryDirectory.appendingPathComponent("shakedock-\(UUID().uuidString).err")
        FileManager.default.createFile(atPath: errURL.path, contents: nil)
        defer { try? FileManager.default.removeItem(at: errURL) }
        let errHandle = try? FileHandle(forWritingTo: errURL)
        p.standardError = errHandle ?? FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        do { try p.run() } catch { throw ConvertError(message: "Couldn't start \(path).") }
        let deadline = Date().addingTimeInterval(timeout)
        while p.isRunning {
            if Date() > deadline {
                p.terminate()
                throw ConvertError(message: "The conversion took too long and was stopped.")
            }
            Thread.sleep(forTimeInterval: 0.05)
        }
        try? errHandle?.close()
        if p.terminationStatus != 0 {
            let msg = (try? String(contentsOf: errURL, encoding: .utf8)) ?? ""
            let trimmed = String(msg.trimmingCharacters(in: .whitespacesAndNewlines).prefix(400))
            throw ConvertError(message: trimmed.isEmpty ? "The converter reported an error." : trimmed)
        }
    }

    private static func sips(_ src: URL, _ dir: URL, format: String, ext: String) throws -> URL {
        let out = dir.appendingPathComponent(src.deletingPathExtension().lastPathComponent + "." + ext)
        try exec("/usr/bin/sips", ["-s", "format", format, src.path, "--out", out.path])
        return out
    }

    private static func textutil(_ src: URL, _ dir: URL, to fmt: String) throws -> URL {
        let out = dir.appendingPathComponent(src.deletingPathExtension().lastPathComponent + "." + fmt)
        try exec("/usr/bin/textutil", ["-convert", fmt, src.path, "-output", out.path])
        return out
    }

    private static func docToPDF(_ src: URL, _ dir: URL) throws -> URL {
        let out = dir.appendingPathComponent(src.deletingPathExtension().lastPathComponent + ".pdf")
        let attr: NSAttributedString
        do { attr = try NSAttributedString(url: src, options: [:], documentAttributes: nil) }
        catch { throw ConvertError(message: "Couldn't read this document.") }

        let info = NSPrintInfo()
        info.leftMargin = 54; info.rightMargin = 54; info.topMargin = 54; info.bottomMargin = 54
        let width = info.paperSize.width - info.leftMargin - info.rightMargin
        let tv = NSTextView(frame: NSRect(x: 0, y: 0, width: width, height: 100))
        tv.textStorage?.setAttributedString(attr)
        tv.textContainer?.containerSize = NSSize(width: width, height: CGFloat.greatestFiniteMagnitude)
        tv.isVerticallyResizable = true
        tv.sizeToFit()

        let op = NSPrintOperation.pdfOperation(with: tv, inside: tv.bounds, toPath: out.path, printInfo: info)
        op.showsPrintPanel = false
        op.showsProgressPanel = false
        guard op.run(), FileManager.default.fileExists(atPath: out.path) else {
            throw ConvertError(message: "PDF export failed.")
        }
        return out
    }

    private static func pdfPages(_ src: URL, _ dir: URL, png: Bool) throws -> URL {
        guard let doc = PDFDocument(url: src) else { throw ConvertError(message: "Couldn't open the PDF.") }
        let folder = dir.appendingPathComponent(src.deletingPathExtension().lastPathComponent + " pages", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for i in 0..<doc.pageCount {
            guard let page = doc.page(at: i) else { continue }
            let box = page.bounds(for: .mediaBox)
            let img = page.thumbnail(of: NSSize(width: box.width * 2, height: box.height * 2), for: .mediaBox)
            guard let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { continue }
            var props: [NSBitmapImageRep.PropertyKey: Any] = [:]
            if !png { props[.compressionFactor] = 0.9 }
            guard let data = rep.representation(using: png ? .png : .jpeg, properties: props) else { continue }
            let num = String(format: "%03d", i + 1)
            try data.write(to: folder.appendingPathComponent("page-\(num).\(png ? "png" : "jpg")"))
        }
        return folder
    }

    private static func pdfText(_ src: URL, _ dir: URL) throws -> URL {
        guard let doc = PDFDocument(url: src), let text = doc.string, !text.isEmpty else {
            throw ConvertError(message: "No selectable text found in this PDF.")
        }
        let out = dir.appendingPathComponent(src.deletingPathExtension().lastPathComponent + ".txt")
        try text.write(to: out, atomically: true, encoding: .utf8)
        return out
    }
}
