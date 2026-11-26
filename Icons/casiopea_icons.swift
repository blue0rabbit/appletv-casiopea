import Foundation
import CoreGraphics
import CoreText
import ImageIO

// Deterministic pseudo-random for reproducible star fields.
var seed: UInt64 = 42
func rnd() -> CGFloat {
    seed = seed &* 6364136223846793005 &+ 1442695040888963407
    return CGFloat((seed >> 33) % 10000) / 10000.0
}

func makeContext(_ w: Int, _ h: Int) -> CGContext {
    return CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                     space: CGColorSpace(name: CGColorSpace.sRGB)!,
                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
}

func savePNG(_ ctx: CGContext, _ path: String) {
    let image = ctx.makeImage()!
    let url = URL(fileURLWithPath: path) as CFURL
    let dest = CGImageDestinationCreateWithURL(url, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, image, nil)
    CGImageDestinationFinalize(dest)
    print("wrote \(path)")
}

func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat) -> CGColor {
    return CGColor(srgbRed: r/255.0, green: g/255.0, blue: b/255.0, alpha: a)
}

// MARK: - Layers

func drawPlanet(_ ctx: CGContext, cx: CGFloat, cy: CGFloat, r: CGFloat) {
    let tilt = CGFloat(-18.0 * .pi / 180.0)
    let ringWidth = r * 0.14
    let ringRX = r * 1.85
    let ringRY = r * 0.62

    func ringArc(_ fromAngle: CGFloat, _ toAngle: CGFloat) {
        ctx.saveGState()
        ctx.translateBy(x: cx, y: cy)
        ctx.rotate(by: tilt)
        ctx.scaleBy(x: 1.0, y: ringRY / ringRX)
        ctx.setStrokeColor(color(255, 255, 255, 0.92))
        ctx.setLineWidth(ringWidth * (ringRX / ringRY) * 0.62)
        ctx.setLineCap(.round)
        ctx.addArc(center: .zero, radius: ringRX, startAngle: fromAngle, endAngle: toAngle, clockwise: false)
        ctx.strokePath()
        ctx.restoreGState()
    }

    // Back half of the ring, then the planet, then the front half.
    ringArc(0, .pi)
    ctx.setFillColor(color(255, 255, 255, 1.0))
    ctx.fillEllipse(in: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2))
    // Subtle crescent shade for depth.
    ctx.setFillColor(color(75, 58, 140, 0.22))
    ctx.fillEllipse(in: CGRect(x: cx - r * 0.92, y: cy - r * 1.08, width: r * 2, height: r * 2))
    ringArc(.pi, 2 * .pi)
}

func drawSparkles(_ ctx: CGContext, _ w: CGFloat, _ h: CGFloat) {
    seed = 7
    for _ in 0..<6 {
        let x = w * (0.12 + rnd() * 0.76)
        let y = h * (0.12 + rnd() * 0.76)
        let s = (2.5 + rnd() * 3.5) * (h / 240.0)
        ctx.setStrokeColor(color(255, 255, 255, 0.85))
        ctx.setLineWidth(s * 0.28)
        ctx.setLineCap(.round)
        ctx.move(to: CGPoint(x: x - s, y: y)); ctx.addLine(to: CGPoint(x: x + s, y: y))
        ctx.move(to: CGPoint(x: x, y: y - s)); ctx.addLine(to: CGPoint(x: x, y: y + s))
        ctx.strokePath()
    }
}

func makeLine(_ text: String, fontName: String, size: CGFloat, alpha: CGFloat, kern: CGFloat) -> CTLine {
    let font = CTFontCreateWithName(fontName as CFString, size, nil)
    let attributes: [NSAttributedString.Key: Any] = [
        NSAttributedString.Key(kCTFontAttributeName as String): font,
        NSAttributedString.Key(kCTForegroundColorAttributeName as String): color(255, 255, 255, alpha),
        NSAttributedString.Key(kCTKernAttributeName as String): kern,
    ]
    return CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
}

func drawText(_ ctx: CGContext, _ text: String, fontName: String, size: CGFloat,
              x: CGFloat, y: CGFloat, alpha: CGFloat, kern: CGFloat) {
    let line = makeLine(text, fontName: fontName, size: size, alpha: alpha, kern: kern)
    ctx.textPosition = CGPoint(x: x, y: y)
    CTLineDraw(line, ctx)
}

func drawCenteredText(_ ctx: CGContext, _ text: String, fontName: String, size: CGFloat,
                      centerX: CGFloat, y: CGFloat, alpha: CGFloat, kern: CGFloat) {
    let line = makeLine(text, fontName: fontName, size: size, alpha: alpha, kern: kern)
    let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
    ctx.textPosition = CGPoint(x: centerX - width / 2.0, y: y)
    CTLineDraw(line, ctx)
}

// MARK: - Outputs

let base = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."
// CASIOPEA_ALTERNATES=1 skips the primary icon flow (see bottom of file).
let alternatesMode = ProcessInfo.processInfo.environment["CASIOPEA_ALTERNATES"] != nil

// The primary icon, top shelf and Remote panel mark come from Icons/logo.png
// (5:3, the tvOS icon ratio); the theme alternates below keep the drawn planet.
let logoURL = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("logo.png")
let logoSource = CGImageSourceCreateWithURL(logoURL as CFURL, nil)!
let logo = CGImageSourceCreateImageAtIndex(logoSource, 0, nil)!
let logoW = CGFloat(logo.width), logoH = CGFloat(logo.height)
// The logo's circle, in logo pixels from the top-left.
let logoCircle = CGRect(x: 358, y: 16, width: 900, height: 900)

func drawLogo(_ ctx: CGContext, x: CGFloat, height: CGFloat) {
    ctx.interpolationQuality = .high
    ctx.draw(logo, in: CGRect(x: x, y: 0, width: logoW * height / logoH, height: height))
}

struct StackSpec { let dir: String; let w: Int; let h: Int; let prefix: String; let hasGlyph: Bool }

let stacks = [
    StackSpec(dir: "App Icon - Small.imagestack", w: 400, h: 240, prefix: "nebula", hasGlyph: true),
    StackSpec(dir: "App Icon - Large.imagestack", w: 1280, h: 768, prefix: "nebula", hasGlyph: false),
]

for spec in (alternatesMode ? [StackSpec]() : stacks) {
    for scale in [1, 2] {
        let w = spec.w * scale, h = spec.h * scale
        let suffix = scale == 1 ? "" : "@2x"

        // Back: the logo, stretched to the icon (same 5:3 ratio).
        var ctx = makeContext(w, h)
        ctx.interpolationQuality = .high
        ctx.draw(logo, in: CGRect(x: 0, y: 0, width: w, height: h))
        savePNG(ctx, "\(base)/\(spec.dir)/Back.imagestacklayer/Content.imageset/\(spec.prefix)-back\(suffix).png")

        // The logo is a single flat image: the other layers stay transparent.
        let layers = ["Middle", "Front"] + (spec.hasGlyph ? ["Glyph"] : [])
        for layer in layers {
            ctx = makeContext(w, h)
            savePNG(ctx, "\(base)/\(spec.dir)/\(layer).imagestacklayer/Content.imageset/\(spec.prefix)-\(layer.lowercased())\(suffix).png")
        }
    }
}

// Top shelf banners: the logo at full height, its edge columns stretched out to
// the banner's sides, and the name to the right of the circle.
struct ShelfSpec { let dir: String; let w: Int; let h: Int; let prefix: String }
let shelves = [
    ShelfSpec(dir: "Top Shelf Image.imageset", w: 1920, h: 720, prefix: "nebula-shelf"),
    ShelfSpec(dir: "Top Shelf Image Wide-1.imageset", w: 2320, h: 720, prefix: "nebula-shelf-wide"),
]

for spec in (alternatesMode ? [ShelfSpec]() : shelves) {
    for scale in [1, 2] {
        let w = spec.w * scale, h = spec.h * scale
        let cw = CGFloat(w), ch = CGFloat(h)
        let suffix = scale == 1 ? "" : "@2x"
        let ctx = makeContext(w, h)
        ctx.interpolationQuality = .high

        let k = ch / logoH
        let circleD = logoCircle.width * k
        let titleSize = ch * 0.19
        let title = makeLine("Casiopea", fontName: "HelveticaNeue-Bold", size: titleSize, alpha: 1.0, kern: titleSize * 0.02)
        let titleW = CGFloat(CTLineGetTypographicBounds(title, nil, nil, nil))
        let gap = ch * 0.06
        let groupX = (cw - (circleD + gap + titleW)) / 2.0
        let logoX = groupX - logoCircle.minX * k
        let logoDrawnW = logoW * k

        let leftEdge = logo.cropping(to: CGRect(x: 2, y: 0, width: 1, height: logo.height))!
        let rightEdge = logo.cropping(to: CGRect(x: logo.width - 3, y: 0, width: 1, height: logo.height))!
        ctx.draw(leftEdge, in: CGRect(x: 0, y: 0, width: max(logoX, 0) + 1, height: ch))
        ctx.draw(rightEdge, in: CGRect(x: logoX + logoDrawnW - 1, y: 0, width: cw - logoX - logoDrawnW + 1, height: ch))
        drawLogo(ctx, x: logoX, height: ch)

        let textX = groupX + circleD + gap
        let centerY = ch - (logoCircle.midY * k)
        ctx.textPosition = CGPoint(x: textX, y: centerY - titleSize * 0.05)
        CTLineDraw(title, ctx)
        drawText(ctx, "WEB BROWSER", fontName: "HelveticaNeue-Medium", size: titleSize * 0.30,
                 x: textX + titleSize * 0.02, y: centerY - titleSize * 0.52, alpha: 0.8, kern: titleSize * 0.12)
        savePNG(ctx, "\(base)/\(spec.dir)/\(spec.prefix)\(suffix).png")
    }
}

// Remote panel mark (header + iPhone home screen icon): the circle, square-cropped.
if !alternatesMode {
    let side = 360
    let ctx = makeContext(side, side)
    ctx.interpolationQuality = .high
    ctx.draw(logo.cropping(to: logoCircle)!, in: CGRect(x: 0, y: 0, width: side, height: side))
    savePNG(ctx, "\(base)/../../RemotePanel/logo.png")

    // In-app mark (privacy cover): the circle alone, transparent outside its rim.
    for scale in [1, 2] {
        let side = 480 * scale
        let s = CGFloat(side)
        let ctx = makeContext(side, side)
        ctx.interpolationQuality = .high
        let rimRadius = s * 433.0 / logoCircle.width
        ctx.addEllipse(in: CGRect(x: s / 2 - rimRadius, y: s / 2 - rimRadius, width: rimRadius * 2, height: rimRadius * 2))
        ctx.clip()
        ctx.draw(logo.cropping(to: logoCircle)!, in: CGRect(x: 0, y: 0, width: s, height: s))
        savePNG(ctx, "\(base)/../Logo.imageset/logo\(scale == 1 ? "" : "@2x").png")
    }
}
print("done")

// MARK: - Per-theme alternate icons (CASIOPEA_ALTERNATES=1)
// Generates one 400x240 imagestack per theme at the asset catalog root, named
// "AppIcon-<Theme>", for use with setAlternateIconName: and the
// ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES build setting.

if ProcessInfo.processInfo.environment["CASIOPEA_ALTERNATES"] != nil {
    // (name, accent RGB) — must match BrowserPreferencesStore's theme table.
    let themes: [(String, CGFloat, CGFloat, CGFloat)] = [
        ("Nebula", 123, 108, 222), ("Ocean", 10, 132, 255), ("Emerald", 48, 209, 88),
        ("Sunset", 255, 159, 10), ("Crimson", 255, 69, 58), ("Rose", 255, 45, 146),
        ("Sky", 100, 210, 255), ("Gold", 255, 214, 10), ("Lavender", 191, 90, 242),
    ]
    let fm = FileManager.default

    func writeJSON(_ path: String, _ contents: String) {
        try! contents.write(toFile: path, atomically: true, encoding: .utf8)
    }

    let layerListJSON = """
    {
      "layers" : [
        { "filename" : "Front.imagestacklayer" },
        { "filename" : "Middle.imagestacklayer" },
        { "filename" : "Back.imagestacklayer" }
      ],
      "info" : { "version" : 1, "author" : "xcode" }
    }
    """
    let infoOnlyJSON = "{ \"info\" : { \"version\" : 1, \"author\" : \"xcode\" } }"

    func imagesJSON(_ name: String) -> String {
        return """
        {
          "images" : [
            { "idiom" : "tv", "filename" : "\(name).png", "scale" : "1x" },
            { "idiom" : "tv", "filename" : "\(name)@2x.png", "scale" : "2x" }
          ],
          "info" : { "version" : 1, "author" : "xcode" }
        }
        """
    }

    for (name, tr, tg, tb) in themes {
        let stackDir = "\(base)/AppIcon-\(name).imagestack"
        for layer in ["Back", "Middle", "Front"] {
            try! fm.createDirectory(atPath: "\(stackDir)/\(layer).imagestacklayer/Content.imageset",
                                    withIntermediateDirectories: true)
            writeJSON("\(stackDir)/\(layer).imagestacklayer/Contents.json", infoOnlyJSON)
            writeJSON("\(stackDir)/\(layer).imagestacklayer/Content.imageset/Contents.json",
                      imagesJSON("icon-\(layer.lowercased())"))
        }
        writeJSON("\(stackDir)/Contents.json", layerListJSON)

        for scale in [1, 2] {
            let w = 400 * scale, h = 240 * scale
            let cw = CGFloat(w), ch = CGFloat(h)
            let suffix = scale == 1 ? "" : "@2x"

            // Back: flat, theme-tinted dark background + dim stars.
            var ctx = makeContext(w, h)
            ctx.setFillColor(color(max(tr * 0.30, 14), max(tg * 0.30, 12), max(tb * 0.30, 22), 1.0))
            ctx.fill(CGRect(x: 0, y: 0, width: cw, height: ch))
            seed = 42
            for _ in 0..<150 {
                let x = rnd() * cw, y = rnd() * ch
                let radius = (0.4 + rnd() * 1.4) * (ch / 240.0)
                let alpha = (0.25 + rnd() * 0.6) * 0.55
                ctx.setFillColor(color(255, 255, 255, alpha))
                ctx.fillEllipse(in: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
            }
            savePNG(ctx, "\(stackDir)/Back.imagestacklayer/Content.imageset/icon-back\(suffix).png")

            // Middle: empty transparent layer (kept for parallax depth parity).
            ctx = makeContext(w, h)
            savePNG(ctx, "\(stackDir)/Middle.imagestacklayer/Content.imageset/icon-middle\(suffix).png")

            // Front: sparkles + planet + caption.
            ctx = makeContext(w, h)
            drawSparkles(ctx, cw, ch)
            drawPlanet(ctx, cx: cw * 0.5, cy: ch * 0.58, r: ch * 0.195)
            let captionSize = ch * 0.082
            drawCenteredText(ctx, "WEB BROWSER", fontName: "HelveticaNeue-Medium", size: captionSize,
                             centerX: cw * 0.5, y: ch * 0.175, alpha: 0.92, kern: captionSize * 0.38)
            savePNG(ctx, "\(stackDir)/Front.imagestacklayer/Content.imageset/icon-front\(suffix).png")
        }
        print("theme icon: AppIcon-\(name)")
    }

    // Flattened previews shown in the settings menu while cycling themes.
    func writePreview(_ name: String, bgR: CGFloat, bgG: CGFloat, bgB: CGFloat) {
        let dir = "\(base)/ThemePreview-\(name).imageset"
        try! fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
        writeJSON("\(dir)/Contents.json", """
        {
          "images" : [
            { "idiom" : "tv", "filename" : "preview.png", "scale" : "1x" }
          ],
          "info" : { "version" : 1, "author" : "xcode" }
        }
        """)
        let w = 800, h = 480
        let cw = CGFloat(w), ch = CGFloat(h)
        let ctx = makeContext(w, h)
        ctx.setFillColor(color(bgR, bgG, bgB, 1.0))
        ctx.fill(CGRect(x: 0, y: 0, width: cw, height: ch))
        seed = 42
        for _ in 0..<150 {
            let x = rnd() * cw, y = rnd() * ch
            let radius = (0.4 + rnd() * 1.4) * (ch / 240.0)
            let alpha = (0.25 + rnd() * 0.6) * 0.55
            ctx.setFillColor(color(255, 255, 255, alpha))
            ctx.fillEllipse(in: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
        }
        drawSparkles(ctx, cw, ch)
        drawPlanet(ctx, cx: cw * 0.5, cy: ch * 0.58, r: ch * 0.195)
        let captionSize = ch * 0.082
        drawCenteredText(ctx, "WEB BROWSER", fontName: "HelveticaNeue-Medium", size: captionSize,
                         centerX: cw * 0.5, y: ch * 0.175, alpha: 0.92, kern: captionSize * 0.38)
        savePNG(ctx, "\(dir)/preview.png")
    }

    writePreview("Classic", bgR: 68, bgG: 52, bgB: 126) // primary icon's flat indigo
    for (name, tr, tg, tb) in themes {
        writePreview(name, bgR: max(tr * 0.30, 14), bgG: max(tg * 0.30, 12), bgB: max(tb * 0.30, 22))
    }
    print("alternates done")
    exit(0)
}
