// Draws the lock screen wallpaper for today.
// .github/workflows/wallpaper.yml runs this every night and publishes wallpaper.png.
//
//   swiftc -O generate.swift -o /tmp/generate
//   /tmp/generate wallpaper.png                (today)
//   /tmp/generate preview.png 2027-03-14       (any other day)

import Compression
import CoreText
import Foundation

// MARK: Settings

let timeZone = TimeZone(identifier: "Asia/Kolkata")!      // decides when a new day starts

let width = 1179          // your iPhone's screen size in pixels
let height = 2556
let background = rgb(0x1A1A1A)
let pastDay = rgb(0xF2F2F2)
let today = rgb(0xEE6B3A)
let futureDay = rgb(0x3F3F3F)
let label = rgb(0x868686)

// Distances below are for a 1179 px wide screen and scale with `width`. The grid sits on
// whole pixels so that every dot is identical: sharper, and much smaller files.
let scale = CGFloat(width) / 1179
let pitch = (32 * scale).rounded() // centre-to-centre distance between dots
let dotRadius = 8.5 * scale
let monthPitch = pitch * 8         // 7 dots plus a one-dot gutter
let firstRowY = (CGFloat(height) * 0.365).rounded()
let labelRise = 23.6 * scale       // month name baseline above its first row
let labelSize = 32 * scale
let footerY = CGFloat(height) * 0.7704
let footerSize = 36.5 * scale

// MARK: Drawing

func rgb(_ hex: Int) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: 1)
}

var calendar = Calendar(identifier: .gregorian)
calendar.timeZone = timeZone
let monthNames = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

func line(_ parts: [(String, CGColor)], size: CGFloat) -> CTLine {
    let font = CTFontCreateUIFontForLanguage(.system, size, nil)!
    let text = NSMutableAttributedString()
    for (string, color) in parts {
        text.append(NSAttributedString(string: string, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
        ]))
    }
    return CTLineCreateWithAttributedString(text)
}

func render(_ date: Date, to url: URL) {
    let year = calendar.component(.year, from: date)
    let dayOfYear = calendar.ordinality(of: .day, in: .year, for: date)!
    let daysInYear = calendar.range(of: .day, in: .year, for: date)!.count

    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    context.setFillColor(background)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    context.setShouldSmoothFonts(false)

    // Core Graphics counts y from the bottom; everything above counts from the top.
    func draw(_ line: CTLine, x: CGFloat, baseline: CGFloat) {
        context.textPosition = CGPoint(x: x, y: CGFloat(height) - baseline)
        CTLineDraw(line, context)
    }

    let left = (CGFloat(width) / 2 - pitch * 11).rounded()
    var ordinal = 0
    for month in 0..<12 {
        let first = calendar.date(from: DateComponents(year: year, month: month + 1, day: 1))!
        let offset = calendar.component(.weekday, from: first) - 1      // weeks start on Sunday
        let days = calendar.range(of: .day, in: .month, for: first)!.count
        let x = left + CGFloat(month % 3) * monthPitch
        let y = firstRowY + CGFloat(month / 3) * monthPitch

        draw(line([(monthNames[month], label)], size: labelSize), x: x - dotRadius, baseline: y - labelRise)

        for day in 0..<days {
            ordinal += 1
            let cell = offset + day
            let cx = x + CGFloat(cell % 7) * pitch
            let cy = CGFloat(height) - (y + CGFloat(cell / 7) * pitch)
            context.setFillColor(ordinal < dayOfYear ? pastDay : ordinal == dayOfYear ? today : futureDay)
            context.fillEllipse(in: CGRect(x: cx - dotRadius, y: cy - dotRadius,
                                           width: dotRadius * 2, height: dotRadius * 2))
        }
    }

    let footer = line([("\(daysInYear - dayOfYear)d left", today),
                       ("\u{2009} · \u{2009}\(dayOfYear * 100 / daysInYear)%", label)], size: footerSize)
    draw(footer, x: (CGFloat(width) - CTLineGetTypographicBounds(footer, nil, nil, nil)) / 2, baseline: footerY)

    do { try png(context).write(to: url) } catch { fatalError("could not write \(url.path): \(error)") }
}

// MARK: PNG
// The image is greys plus one accent colour, so a 256-colour palette holds it and keeps the file
// tiny. That matters because a new version is committed every day.

let accentSteps = 64
let greySteps = 256 - accentSteps
let palette: [[UInt8]] = {
    func bytes(_ c: CGColor) -> [CGFloat] { c.components!.prefix(3).map { $0 * 255 } }
    func mix(_ a: CGColor, _ b: CGColor, _ t: CGFloat) -> [UInt8] {
        zip(bytes(a), bytes(b)).map { UInt8(($0 + ($1 - $0) * t).rounded()) }
    }
    return (0..<greySteps).map { mix(background, pastDay, CGFloat($0) / CGFloat(greySteps - 1)) }
        + (0..<accentSteps).map { mix(background, today, CGFloat($0) / CGFloat(accentSteps - 1)) }
}()

func png(_ context: CGContext) -> Data {
    let pixels = context.data!.assumingMemoryBound(to: UInt8.self)
    var indexes: [UInt32: UInt8] = [:]
    var raw = [UInt8]()
    raw.reserveCapacity((width + 1) * height)
    for y in 0..<height {
        raw.append(0)       // no row filter
        for x in 0..<width {
            let p = pixels + y * context.bytesPerRow + x * 4
            let key = UInt32(p[0]) << 16 | UInt32(p[1]) << 8 | UInt32(p[2])
            if let known = indexes[key] { raw.append(known); continue }
            let nearest = palette.indices.min { distance(palette[$0], p) < distance(palette[$1], p) }!
            indexes[key] = UInt8(nearest)
            raw.append(UInt8(nearest))
        }
    }

    var deflated = [UInt8](repeating: 0, count: raw.count + 1024)
    let size = compression_encode_buffer(&deflated, deflated.count, raw, raw.count, nil, COMPRESSION_ZLIB)
    precondition(size > 0, "compression failed")
    var a: UInt32 = 1, b: UInt32 = 0
    for byte in raw { a = (a + UInt32(byte)) % 65521; b = (b + a) % 65521 }

    var out = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
    func chunk(_ name: String, _ body: [UInt8]) {
        let content = Array(name.utf8) + body
        out.append(contentsOf: big(UInt32(body.count)) + content + big(crc(content)))
    }
    chunk("IHDR", big(UInt32(width)) + big(UInt32(height)) + [8, 3, 0, 0, 0])
    chunk("sRGB", [0])
    chunk("PLTE", palette.flatMap { $0 })
    chunk("IDAT", [0x78, 0x9C] + deflated[..<size] + big(b << 16 | a))
    chunk("IEND", [])
    return out
}

func distance(_ c: [UInt8], _ p: UnsafeMutablePointer<UInt8>) -> Int {
    (0..<3).reduce(0) { let d = Int(c[$1]) - Int(p[$1]); return $0 + d * d }
}

func big(_ v: UInt32) -> [UInt8] { [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: v >> $0) } }

func crc(_ bytes: [UInt8]) -> UInt32 {
    ~bytes.reduce(~UInt32(0)) { crcTable[Int(UInt8(truncatingIfNeeded: $0) ^ $1)] ^ ($0 >> 8) }
}

let crcTable: [UInt32] = (0..<256).map { n in
    (0..<8).reduce(UInt32(n)) { c, _ in c & 1 == 1 ? 0xEDB88320 ^ (c >> 1) : c >> 1 }
}

// MARK: Command line

let format = DateFormatter()
format.calendar = calendar
format.timeZone = calendar.timeZone
format.locale = Locale(identifier: "en_US_POSIX")
format.dateFormat = "yyyy-MM-dd"

let arguments = Array(CommandLine.arguments.dropFirst())
guard let output = arguments.first, arguments.count <= 2,
      let date = arguments.count == 2 ? format.date(from: arguments[1]) : Date() else {
    print("usage: generate out.png [yyyy-MM-dd]")
    exit(1)
}
render(date, to: URL(fileURLWithPath: output))
print("Drew \(format.string(from: date))")
