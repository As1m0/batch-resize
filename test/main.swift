// Run with ./build.sh test
import Foundation
import ImageIO
import UniformTypeIdentifiers

let fm = FileManager.default
let dir = fm.temporaryDirectory.appendingPathComponent("batchresize-test-\(UUID().uuidString)")
try fm.createDirectory(at: dir, withIntermediateDirectories: true)

var failed = 0
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if !ok { failed += 1; print("FAIL line \(line): \(what)") }
}

/// Four different quadrant colours, so any wrong rotation or mirroring shows up.
@discardableResult
func make(_ name: String, _ type: UTType, _ w: Int, _ h: Int, orientation: Int = 1, clear: Bool = false, bits: Int = 8,
          space: CFString = CGColorSpace.sRGB, date: String? = nil) -> URL {
    let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: bits, bytesPerRow: 0, space: CGColorSpace(name: space)!,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | (bits == 16 ? CGBitmapInfo.byteOrder16Little.rawValue : 0))!
    let x = w / 2, y = h / 2
    if !clear {
        for (i, rgb) in [(1.0, 0.0, 0.0), (0.0, 1.0, 0.0), (0.0, 0.0, 1.0), (1.0, 1.0, 0.0)].enumerated() {
            c.setFillColor(CGColor(srgbRed: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1))
            c.fill(CGRect(x: i % 2 * x, y: i / 2 * y, width: x, height: y))
        }
    }
    let url = dir.appendingPathComponent(name)
    let d = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil)!
    var p: [CFString: Any] = [kCGImagePropertyOrientation: orientation,
                              kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 47.5, kCGImagePropertyGPSLatitudeRef: "N"]]
    if let date { p[kCGImagePropertyExifDictionary] = [kCGImagePropertyExifDateTimeOriginal: date] }
    CGImageDestinationAddImage(d, c.makeImage()!, p as CFDictionary)
    precondition(CGImageDestinationFinalize(d))
    return url
}

func image(_ url: URL, upright: Bool = false) -> CGImage {
    let src = CGImageSourceCreateWithURL(url as CFURL, nil)!
    if !upright { return CGImageSourceCreateImageAtIndex(src, 0, nil)! }
    return CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 1000] as CFDictionary)!
}

/// RGBA at the centre of each quadrant.
func quadrants(_ img: CGImage) -> [Int] {
    var px = [UInt8](repeating: 0, count: 16)
    let c = CGContext(data: &px, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 8, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.interpolationQuality = .none
    c.draw(img, in: CGRect(x: 0, y: 0, width: 2, height: 2))
    return px.map { Int(($0 / 128)) }
}

func props(_ url: URL) -> [CFString: Any] {
    CGImageSourceCopyPropertiesAtIndex(CGImageSourceCreateWithURL(url as CFURL, nil)!, 0, nil) as! [CFString: Any]
}

// Sizes
let photo = Item(make("photo.png", .png, 400, 200))!
func size(_ w: String, _ h: String, stretch: Bool = false, noEnlarge: Bool = true) -> [Int] {
    let r = Settings(width: w, height: h, stretch: stretch, noEnlarge: noEnlarge).outputSize(photo)
    return [r.width, r.height]
}
check(size("", "") == [400, 200], "empty keeps size")
check(size("100", "") == [100, 50], "width only")
check(size("", "100") == [200, 100], "height only")
check(size("100", "100") == [100, 50], "fits in box")
check(size("100", "100", stretch: true) == [100, 100], "stretch")
check(size("100", "", stretch: true) == [100, 50], "stretch needs both")
check(size("800", "") == [400, 200], "no enlarge")
check(size("800", "", noEnlarge: false) == [800, 400], "enlarge")
for bad in ["0", "-5", "abc", "1.5", "99999999999999999999", "30001"] { check(Settings(width: bad).problem != nil, "rejects \(bad)") }
check(Settings(width: "1920", height: "").problem == nil, "accepts 1920")

// Every format from every readable format, with exact pixel size and no leftovers
for (ext, type) in [("jpg", UTType.jpeg), ("png", .png), ("tiff", .tiff), ("heic", .heic), ("gif", .gif)] {
    let item = Item(make("from-\(ext).\(ext)", type, 400, 200))!
    for f in Format.allCases {
        let s = Settings(width: "100", format: f, folder: dir.appendingPathComponent("formats"))
        let p = plan([item], s)[0]
        try export(p, s)
        let img = image(p.output!)
        check(img.width == 100 && img.height == 50, "\(ext) to \(f) size")
        check(CGImageSourceGetType(CGImageSourceCreateWithURL(p.output! as CFURL, nil)!)! as String == f.type.identifier, "\(ext) to \(f) type")
        check(quadrants(img) == quadrants(image(item.url)), "\(ext) to \(f) picture")
    }
}

// All eight EXIF orientations come out upright, matching ImageIO's own rotation
for o in 1...8 {
    let item = Item(make("turn\(o).jpg", .jpeg, 400, 200, orientation: o))!
    let upright = o >= 5 ? (200, 400) : (400, 200)
    check((item.width, item.height) == upright, "orientation \(o) size")
    let s = Settings(width: "100", format: .png, folder: dir.appendingPathComponent("turned"))
    let p = plan([item], s)[0]
    try export(p, s)
    check(quadrants(image(p.output!)) == quadrants(image(item.url, upright: true)), "orientation \(o) picture")
    check((props(p.output!)[kCGImagePropertyOrientation] as? Int ?? 1) == 1, "orientation \(o) tag reset")
}

// Transparency, colour profile, bit depth, metadata
do {
    let clear = Item(make("clear.png", .png, 40, 40, clear: true))!
    var s = Settings(width: "20", format: .jpg)
    var p = plan([clear], s)[0]
    try export(p, s)
    check(quadrants(image(p.output!)).allSatisfy { $0 == 1 }, "transparent becomes white in JPG")
    s.format = .png
    p = plan([clear], s)[0]
    try export(p, s)
    check(quadrants(image(p.output!)).allSatisfy { $0 == 0 }, "transparent stays in PNG")

    let deep = Item(make("deep.tiff", .tiff, 40, 40, bits: 16, space: CGColorSpace.displayP3, date: "2024:03:09 10:20:30"))!
    for f in Format.allCases {
        let s = Settings(width: "20", format: f)
        let p = plan([deep], s)[0]
        try export(p, s)
        let img = image(p.output!), info = props(p.output!)
        check(img.colorSpace?.name == CGColorSpace.displayP3, "\(f) keeps P3, got \(String(describing: img.colorSpace?.name))")
        check(img.bitsPerComponent == (f == .jpg ? 8 : 16), "\(f) bit depth")
        check((info[kCGImagePropertyExifDictionary] as? [CFString: Any])?[kCGImagePropertyExifDateTimeOriginal] as? String == "2024:03:09 10:20:30", "\(f) keeps date")
        check((info[kCGImagePropertyGPSDictionary] as? [CFString: Any])?[kCGImagePropertyGPSLatitude] as? Double == 47.5, "\(f) keeps GPS")
    }
}

// Renaming
let trip = Item(make("My Trip_Árvíz 01.png", .png, 40, 20, date: "2024:03:09 10:20:30"))!
let two = Item(make("IMG_0002.png", .png, 40, 20))!
func names(_ s: Settings, _ items: [Item] = [trip, two]) -> [String] { plan(items, s).map { $0.output?.lastPathComponent ?? "nil" } }
check(names(Settings(format: .png)) == ["My Trip_Árvíz 01.png", "IMG_0002.png"], "keep")
check(names(Settings(mode: .affix, prefix: "a/", suffix: ":z"), [two]) == ["a-IMG_0002-z.jpg"], "prefix, suffix, illegal characters")
check(names(Settings(mode: .number, base: "holiday", start: 9)) == ["holiday-009.jpg", "holiday-010.jpg"], "number")
check(names(Settings(mode: .number, base: "", start: 999)) == ["0999.jpg", "1000.jpg"], "number width")
check(names(Settings(width: "20", mode: .dimensions), [two]) == ["IMG_0002_20x10.jpg"], "dimensions")
check(names(Settings(mode: .date), [trip]) == ["2024-03-09-001.jpg"], "date")
check(names(Settings(mode: .clean), [trip]) == ["my-trip-árvíz-01.jpg"], "clean")
for (old, new) in [("04006381333931- T1-100000001", "4006381333931"), ("4006381333931-T2-1", "4006381333931"), ("0123456789012- T1-1", "123456789012"), ("00000096385074- T1-100000003", "96385074"),
                   ("00123456789012", "123456789012"), ("00000000000000- T1-1", "00000000000000- T1-1"), ("20240309_101500", "20240309_101500"), ("100000001- T1", "100000001- T1")] {
    let item = Item(make("\(old).png", .png, 40, 20))!
    check(names(Settings(mode: .barcode), [item]) == ["\(new).jpg"], "barcode \(old)")
}
let sides = ["04006381333931- T1-100000001", "04006381333931- T2-100000002"].map { Item(make("\($0).png", .png, 40, 20))! }
check(names(Settings(mode: .barcode), sides) == ["4006381333931.jpg", "4006381333931-1.jpg"], "same barcode twice")
check(names(Settings(mode: .regex, find: #"IMG_0*(\d+)"#, replace: "photo $1"), [two]) == ["photo 2.jpg"], "regex group")
check(names(Settings(mode: .regex, find: ".*", replace: "")) == ["nil", "nil"], "empty name refused")
check(names(Settings(mode: .regex, find: "^.+$", replace: "x")) == ["x.jpg", "x-1.jpg"], "clash inside batch")
check(names(Settings(mode: .regex, find: "^.+$", replace: "../../etc")).allSatisfy { !$0.contains("/") && $0.hasPrefix("-") }, "can't escape folder")
check(Settings(mode: .regex, find: "(").problem != nil, "bad regex reported")
check(Settings(mode: .regex, find: "").problem == nil, "empty regex allowed")

// Nothing is overwritten; same format and size is a byte-for-byte copy
do {
    let s = Settings(format: .png, folder: dir.appendingPathComponent("clash"))
    let first = plan([two], s)[0]
    try export(first, s)
    let original = try Data(contentsOf: two.url)
    check(try Data(contentsOf: first.output!) == original, "exact copy")
    check((try? export(first, s)) == nil, "refuses to overwrite")
    check(try Data(contentsOf: first.output!) == original, "existing file untouched")
    check(names(s, [two]) == ["IMG_0002-1.png"], "numbered around existing file")
}

// A bad file is reported and the rest still finish
do {
    let doomed = Item(make("doomed.png", .png, 40, 20))!
    try Data("not an image".utf8).write(to: doomed.url)
    check(Item(doomed.url) == nil, "non-image skipped")
    let many = (0..<12).map { Item(make("many\($0).png", .png, 40, 20))! }
    let s = Settings(width: "10", folder: dir.appendingPathComponent("many"))
    actor Log { var ok = 0, bad = 0; func add(_ e: String?) { if e == nil { ok += 1 } else { bad += 1 } } }
    let log = Log()
    await exportAll(plan(many + [doomed], s), s) { _, error in await log.add(error) }
    let (ok, bad) = (await log.ok, await log.bad)
    check(ok == 12 && bad == 1, "12 saved and 1 failed, got \(ok) and \(bad)")
}

let leftovers = fm.enumerator(at: dir, includingPropertiesForKeys: nil)!.compactMap { $0 as? URL }.filter { $0.pathExtension == "tmp" }
check(leftovers.isEmpty, "no temp files left")

try? fm.removeItem(at: dir)
print(failed == 0 ? "All tests passed" : "\(failed) failed")
exit(failed == 0 ? 0 : 1)
