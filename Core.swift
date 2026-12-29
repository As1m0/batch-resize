import Foundation
import ImageIO
import UniformTypeIdentifiers

let maxPixels = 30_000

enum Format: String, CaseIterable, Codable {
    case jpg, png, tiff
    var type: UTType { self == .jpg ? .jpeg : self == .png ? .png : .tiff }
}

enum RenameMode: String, CaseIterable, Codable {
    case keep = "Keep name"
    case affix = "Add prefix / suffix"
    case number = "Name + number"
    case dimensions = "Add dimensions"
    case date = "Date taken + number"
    case clean = "Lowercase with dashes"
    case barcode = "Barcode only"
    case regex = "Regex find & replace"
}

struct Settings: Codable, Equatable {
    var width = "", height = ""
    var stretch = false, noEnlarge = true
    var format = Format.jpg
    var quality = 0.85
    var mode = RenameMode.keep
    var prefix = "", suffix = ""
    var base = "image", start = 1
    var find = "", replace = ""
    var folder: URL?

    /// Shown to the user; export is blocked while this is non-nil.
    var problem: String? {
        for text in [width, height] where !text.isEmpty {
            guard let n = Int(text), (1...maxPixels).contains(n) else {
                return "Width and height must be whole numbers from 1 to \(maxPixels)."
            }
        }
        if mode == .regex {
            do { _ = try NSRegularExpression(pattern: find.isEmpty ? "x" : find) }
            catch { return "That regex isn't valid. Check brackets and backslashes." }
        }
        return nil
    }

    func outputSize(_ item: Item) -> (width: Int, height: Int) {
        let w = Int(width), h = Int(height)
        if stretch, let w, let h { return (w, h) }
        let ratios = [w.map { Double($0) / Double(item.width) }, h.map { Double($0) / Double(item.height) }]
        var scale = ratios.compactMap { $0 }.min() ?? 1
        if noEnlarge { scale = min(scale, 1) }
        return (max(1, Int((Double(item.width) * scale).rounded())), max(1, Int((Double(item.height) * scale).rounded())))
    }
}

struct Item: Identifiable, Hashable {
    let url: URL, width: Int, height: Int, date: Date, type: String
    var id: URL { url }

    init?(_ url: URL) {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil), let type = CGImageSourceGetType(src) as String?,
              let p = CGImageSourceCopyPropertiesAtIndex(src, CGImageSourceGetPrimaryImageIndex(src), nil) as? [CFString: Any],
              let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int, w > 0, h > 0
        else { return nil }
        let turned = (p[kCGImagePropertyOrientation] as? Int ?? 1) >= 5
        self.url = url
        self.type = type
        width = turned ? h : w
        height = turned ? w : h
        let taken = (p[kCGImagePropertyExifDictionary] as? [CFString: Any])?[kCGImagePropertyExifDateTimeOriginal] as? String
        let created = (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate
        date = taken.flatMap(dateFormatter("yyyy:MM:dd HH:mm:ss").date) ?? created ?? Date()
    }
}

struct Planned: Identifiable, Sendable {
    let item: Item, output: URL?, width: Int, height: Int
    var id: URL { item.url }
}

func dateFormatter(_ format: String) -> DateFormatter {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = format
    return f
}

/// Works out every output name up front, so the preview shows exactly what export will write.
/// `output` is nil when the rename leaves nothing to call the file.
func plan(_ items: [Item], _ s: Settings) -> [Planned] {
    let regex = s.mode == .regex && !s.find.isEmpty ? try? NSRegularExpression(pattern: s.find) : nil
    let day = dateFormatter("yyyy-MM-dd")
    let digits = max(3, String(s.start + max(0, items.count - 1)).count)
    var taken = Set<String>(), next = [String: Int]()

    return items.enumerated().map { index, item in
        let size = s.outputSize(item)
        let old = item.url.deletingPathExtension().lastPathComponent.precomposedStringWithCanonicalMapping
        let number = String(format: "%0\(digits)d", s.start + index)
        var stem: String
        switch s.mode {
        case .keep: stem = old
        case .affix: stem = s.prefix + old + s.suffix
        case .number: stem = s.base.isEmpty ? number : "\(s.base)-\(number)"
        case .dimensions: stem = "\(old)_\(size.width)x\(size.height)"
        case .date: stem = "\(day.string(from: item.date))-\(number)"
        case .clean:
            stem = old.lowercased().replacingOccurrences(of: #"[^\p{L}\p{M}\p{N}]+"#, with: "-", options: .regularExpression)
                .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        case .barcode:
            // "00000096385074- T1-100000003" -> "96385074"; names that don't start with 13 or 14 digits stay as they are.
            stem = old.replacingOccurrences(of: #"^(?=\d{13,14}(?!\d))0*([1-9]\d*).*$"#, with: "$1", options: .regularExpression)
        case .regex:
            stem = regex?.stringByReplacingMatches(in: old, range: NSRange(old.startIndex..., in: old), withTemplate: s.replace) ?? old
        }
        // "/" and ":" can't be in a Mac file name, and a leading dot would hide the file.
        stem = stem.replacingOccurrences(of: #"[/:\x00-\x1f]"#, with: "-", options: .regularExpression)
            .replacingOccurrences(of: #"^[.\s]+|\s+$"#, with: "", options: .regularExpression)
        guard !stem.isEmpty else { return Planned(item: item, output: nil, width: size.width, height: size.height) }

        let folder = s.folder ?? item.url.deletingLastPathComponent().appendingPathComponent("Resized")
        // Lowercased because Mac disks treat A.jpg and a.jpg as the same file.
        let key = folder.appendingPathComponent(stem).path.lowercased()
        while true {
            let n = next[key, default: 0]
            next[key] = n + 1
            let url = folder.appendingPathComponent("\(stem)\(n == 0 ? "" : "-\(n)").\(s.format.rawValue)")
            if !FileManager.default.fileExists(atPath: url.path), taken.insert(url.path.lowercased()).inserted {
                return Planned(item: item, output: url, width: size.width, height: size.height)
            }
        }
    }
}

struct Failure: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

func export(_ p: Planned, _ s: Settings) throws {
    guard let output = p.output else { throw Failure("The new name would be empty.") }
    guard p.width <= maxPixels, p.height <= maxPixels else { throw Failure("The result would be larger than \(maxPixels) pixels.") }
    let fm = FileManager.default
    let folder = output.deletingLastPathComponent()
    let temp = folder.appendingPathComponent(".\(UUID().uuidString).tmp")
    defer { try? fm.removeItem(at: temp) }

    if p.item.type == s.format.type.identifier, p.width == p.item.width, p.height == p.item.height {
        // Nothing to change but the name: copy the bytes rather than lose quality re-compressing.
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try fm.copyItem(at: p.item.url, to: temp)
    } else {
        guard let src = CGImageSourceCreateWithURL(p.item.url as CFURL, nil) else { throw Failure("The file can't be opened.") }
        // ponytail: one image per file, so extra TIFF pages and GIF frames are dropped.
        let index = CGImageSourceGetPrimaryImageIndex(src)
        guard let image = CGImageSourceCreateImageAtIndex(src, index, nil) else { throw Failure("The image is damaged or unsupported.") }
        let props = CGImageSourceCopyPropertiesAtIndex(src, index, nil) as? [CFString: Any] ?? [:]
        let result = try resize(image, orientation: props[kCGImagePropertyOrientation] as? Int ?? 1, p.width, p.height, jpg: s.format == .jpg)

        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        guard let dest = CGImageDestinationCreateWithURL(temp as CFURL, s.format.type.identifier as CFString, 1, nil) else {
            throw Failure("Can't write to the output folder.")
        }
        CGImageDestinationAddImage(dest, result, metadata(props, s) as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw Failure("The new image couldn't be saved.") }
    }
    // Moving fails if the name got taken meanwhile, so an existing file is never replaced.
    try fm.moveItem(at: temp, to: output)
}

private func resize(_ image: CGImage, orientation o: Int, _ width: Int, _ height: Int, jpg: Bool) throws -> CGImage {
    let opaque = jpg || [.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
    let alpha = (opaque ? CGImageAlphaInfo.noneSkipLast : .premultipliedLast).rawValue
    let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
    // ponytail: grey, CMYK and indexed images become sRGB; RGB ones keep their own profile.
    let own = image.colorSpace.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil } ?? srgb
    func context(_ bits: Int, _ space: CGColorSpace) -> CGContext? {
        CGContext(data: nil, width: width, height: height, bitsPerComponent: bits, bytesPerRow: 0, space: space,
                  bitmapInfo: alpha | (bits == 16 ? CGBitmapInfo.byteOrder16Little.rawValue : 0))
    }
    let deep = image.bitsPerComponent > 8 && !jpg
    guard let c = (deep ? context(16, own) : nil) ?? context(8, own) ?? context(8, srgb) else {
        throw Failure("There isn't enough memory for an image this large.")
    }
    let w = CGFloat(width), h = CGFloat(height)
    if opaque {
        c.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        c.fill(CGRect(x: 0, y: 0, width: w, height: h))
    }
    c.interpolationQuality = .high
    // Turn the pixels upright for EXIF orientations 2-8.
    switch o {
    case 3, 4: c.translateBy(x: w, y: h); c.rotate(by: .pi)
    case 5, 8: c.translateBy(x: w, y: 0); c.rotate(by: .pi / 2)
    case 6, 7: c.translateBy(x: 0, y: h); c.rotate(by: -.pi / 2)
    default: break
    }
    let box = o >= 5 ? CGSize(width: h, height: w) : CGSize(width: w, height: h)
    if [2, 4, 5, 7].contains(o) { c.translateBy(x: box.width, y: 0); c.scaleBy(x: -1, y: 1) }
    c.draw(image, in: CGRect(origin: .zero, size: box))
    guard let result = c.makeImage() else { throw Failure("The image couldn't be resized.") }
    return result
}

/// Keeps camera, GPS and caption data, minus the fields that describe the old pixels.
private func metadata(_ props: [CFString: Any], _ s: Settings) -> [CFString: Any] {
    var out = [CFString: Any]()
    for key in [kCGImagePropertyGPSDictionary, kCGImagePropertyIPTCDictionary, kCGImagePropertyDPIWidth, kCGImagePropertyDPIHeight] {
        out[key] = props[key]
    }
    var exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
    for key in [kCGImagePropertyExifPixelXDimension, kCGImagePropertyExifPixelYDimension, kCGImagePropertyExifColorSpace] { exif[key] = nil }
    if !exif.isEmpty { out[kCGImagePropertyExifDictionary] = exif }

    let keep = [kCGImagePropertyTIFFMake, kCGImagePropertyTIFFModel, kCGImagePropertyTIFFSoftware, kCGImagePropertyTIFFDateTime,
                kCGImagePropertyTIFFArtist, kCGImagePropertyTIFFCopyright, kCGImagePropertyTIFFImageDescription]
    var tiff = (props[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]).filter { keep.contains($0.key) }
    if s.format == .tiff { tiff[kCGImagePropertyTIFFCompression] = 5 } // LZW, lossless
    if !tiff.isEmpty { out[kCGImagePropertyTIFFDictionary] = tiff }

    out[kCGImagePropertyOrientation] = 1
    if s.format == .jpg { out[kCGImageDestinationLossyCompressionQuality] = s.quality }
    return out
}

/// Runs four images at a time and reports each one as it finishes (nil error = saved).
func exportAll(_ plan: [Planned], _ s: Settings, done: @escaping @Sendable (URL, String?) async -> Void) async {
    await withTaskGroup(of: (URL, String?).self) { group in
        for (i, p) in plan.enumerated() {
            if i >= 4, let r = await group.next() { await done(r.0, r.1) }
            if Task.isCancelled { break }
            group.addTask {
                autoreleasepool {
                    do { try export(p, s); return (p.id, nil) } catch { return (p.id, error.localizedDescription) }
                }
            }
        }
        for await r in group { await done(r.0, r.1) }
    }
}
