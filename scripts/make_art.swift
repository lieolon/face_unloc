// Рисует графику FaceUnlock: иконку приложения (.icns + PNG) и фон DMG.
//   swift scripts/make_art.swift
// Результат: Resources/AppIcon.icns, docs/icon.png, Resources/dmg-background.png (+@2x).
// Знак — открытый замок с лицом: свой, не похож на значок Face ID и не использует SF Symbols.
import AppKit
import CoreGraphics
import Foundation

let root = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : FileManager.default.currentDirectoryPath)

func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}

/// Контекст с началом координат в левом верхнем углу.
func makeContext(_ w: Int, _ h: Int) -> CGContext {
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.translateBy(x: 0, y: CGFloat(h))
    ctx.scaleBy(x: 1, y: -1)
    ctx.interpolationQuality = .high
    ctx.setShouldAntialias(true)
    return ctx
}

func savePNG(_ img: CGImage, _ url: URL) {
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, img, nil)
    CGImageDestinationFinalize(dest)
}

/// Знак «замок с лицом» в квадрате side×side с началом в (ox, oy). `cut` вырезает черты лица (видно фон).
func drawGlyph(_ ctx: CGContext, ox: CGFloat, oy: CGFloat, side s: CGFloat, color: CGColor) {
    let u = s / 1000 // единица сетки
    ctx.saveGState()
    ctx.translateBy(x: ox, y: oy)
    ctx.beginTransparencyLayer(auxiliaryInfo: nil)

    // Дужка: левая нога уходит в корпус, правая приподнята — замок открыт.
    let shackle = CGMutablePath()
    let cx = 500 * u, legDX = 155 * u, top = 255 * u, arcY = 420 * u
    shackle.move(to: CGPoint(x: cx - legDX, y: 560 * u))
    shackle.addLine(to: CGPoint(x: cx - legDX, y: arcY))
    shackle.addArc(center: CGPoint(x: cx, y: arcY), radius: legDX, startAngle: .pi, endAngle: 0, clockwise: false)
    shackle.addLine(to: CGPoint(x: cx + legDX, y: 418 * u))
    _ = top
    ctx.addPath(shackle)
    ctx.setStrokeColor(color)
    ctx.setLineWidth(78 * u)
    ctx.setLineCap(.round)
    ctx.strokePath()

    // Корпус.
    let body = CGRect(x: 235 * u, y: 520 * u, width: 530 * u, height: 400 * u)
    ctx.addPath(CGPath(roundedRect: body, cornerWidth: 110 * u, cornerHeight: 110 * u, transform: nil))
    ctx.setFillColor(color)
    ctx.fillPath()

    // Лицо вырезаем — сквозь него виден фон.
    ctx.setBlendMode(.destinationOut)
    ctx.setFillColor(rgb(0x000000))
    for ex in [cx - 105 * u, cx + 105 * u] {
        let eye = CGRect(x: ex - 27 * u, y: 625 * u, width: 54 * u, height: 92 * u)
        ctx.addPath(CGPath(roundedRect: eye, cornerWidth: 27 * u, cornerHeight: 27 * u, transform: nil))
        ctx.fillPath()
    }
    let smile = CGMutablePath()
    smile.addArc(center: CGPoint(x: cx, y: 735 * u), radius: 125 * u, startAngle: .pi * 0.18, endAngle: .pi * 0.82, clockwise: false)
    ctx.addPath(smile)
    ctx.setStrokeColor(rgb(0x000000))
    ctx.setLineWidth(46 * u)
    ctx.setLineCap(.round)
    ctx.strokePath()

    ctx.endTransparencyLayer()
    ctx.restoreGState()
}

// MARK: - Иконка 1024 (сетка macOS: «скруглённый квадрат» 824 с тенью)

func renderIcon() -> CGImage {
    let n = 1024
    let ctx = makeContext(n, n)
    let rect = CGRect(x: 100, y: 100, width: 824, height: 824)
    let shape = CGPath(roundedRect: rect, cornerWidth: 186, cornerHeight: 186, transform: nil)

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: 10), blur: 24, color: rgb(0x000000, 0.30))
    ctx.addPath(shape)
    ctx.setFillColor(rgb(0x3A3FD8))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(shape)
    ctx.clip()
    let grad = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [rgb(0x5B4BF5), rgb(0x2F6BEA), rgb(0x10C2C8)] as CFArray, locations: [0, 0.55, 1])!
    ctx.drawLinearGradient(grad, start: CGPoint(x: 180, y: 100), end: CGPoint(x: 844, y: 924), options: [])
    // Мягкий блик сверху.
    let glow = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [rgb(0xFFFFFF, 0.22), rgb(0xFFFFFF, 0)] as CFArray, locations: [0, 1])!
    ctx.drawRadialGradient(glow, startCenter: CGPoint(x: 380, y: 160), startRadius: 0, endCenter: CGPoint(x: 380, y: 160), endRadius: 620, options: [])
    // «Луч сканирования» за знаком.
    ctx.setStrokeColor(rgb(0xFFFFFF, 0.16))
    ctx.setLineWidth(14)
    for r in [300.0, 360.0] {
        ctx.addArc(center: CGPoint(x: 512, y: 560), radius: r, startAngle: .pi * 1.12, endAngle: .pi * 1.88, clockwise: false)
        ctx.strokePath()
    }
    ctx.restoreGState()

    // Тень под знаком и сам знак.
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: 14), blur: 30, color: rgb(0x0B1A5C, 0.35))
    drawGlyph(ctx, ox: 212, oy: 150, side: 600, color: rgb(0xFFFFFF))
    ctx.restoreGState()
    return ctx.makeImage()!
}

func scaled(_ img: CGImage, _ size: Int) -> CGImage {
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.interpolationQuality = .high
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: size, height: size))
    return ctx.makeImage()!
}

let icon = renderIcon()
let iconset = FileManager.default.temporaryDirectory.appendingPathComponent("AppIcon-\(getpid()).iconset")
try? FileManager.default.removeItem(at: iconset)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    savePNG(scaled(icon, base), iconset.appendingPathComponent("icon_\(base)x\(base).png"))
    savePNG(scaled(icon, base * 2), iconset.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
let icns = root.appendingPathComponent("Resources/AppIcon.icns")
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", iconset.path, "-o", icns.path]
try p.run(); p.waitUntilExit()
try? FileManager.default.removeItem(at: iconset)
savePNG(scaled(icon, 512), root.appendingPathComponent("docs/icon.png"))
print("✅ \(icns.path)")

// MARK: - Фон DMG 640×430 (+@2x): светлый градиент, стрелка «в Программы», подпись

func renderDMGBackground(scale: CGFloat) -> CGImage {
    let w = Int(640 * scale), h = Int(430 * scale)
    let ctx = makeContext(w, h)
    ctx.scaleBy(x: scale, y: scale)
    let grad = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [rgb(0xF6F7FF), rgb(0xE6F7F8)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(grad, start: .zero, end: CGPoint(x: 640, y: 430), options: [])

    // Стрелка между иконками (иконки стоят в (160,165) и (480,165) — см. scripts/dmg_settings.py).
    ctx.setStrokeColor(rgb(0x4B5BE8, 0.55))
    ctx.setLineWidth(6)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.setLineDash(phase: 0, lengths: [2, 14])
    ctx.move(to: CGPoint(x: 252, y: 165)); ctx.addLine(to: CGPoint(x: 378, y: 165))
    ctx.strokePath()
    ctx.setLineDash(phase: 0, lengths: [])
    ctx.move(to: CGPoint(x: 362, y: 149)); ctx.addLine(to: CGPoint(x: 384, y: 165)); ctx.addLine(to: CGPoint(x: 362, y: 181))
    ctx.strokePath()

    // Текст (NSString рисует в «перевёрнутом» контексте корректно через NSGraphicsContext flipped:true).
    let ns = NSGraphicsContext(cgContext: ctx, flipped: true)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ns
    let para = NSMutableParagraphStyle(); para.alignment = .center
    let ink = NSColor(srgbRed: 0.16, green: 0.18, blue: 0.35, alpha: 1)
    let soft = NSColor(srgbRed: 0.35, green: 0.37, blue: 0.5, alpha: 1)
    // Две строки: английская крупно, русская под ней.
    ("Drag FaceUnlock to Applications" as NSString).draw(
        in: CGRect(x: 0, y: 22, width: 640, height: 28),
        withAttributes: [.font: NSFont.systemFont(ofSize: 18, weight: .semibold), .foregroundColor: ink, .paragraphStyle: para])
    ("Перетащите FaceUnlock в «Программы»" as NSString).draw(
        in: CGRect(x: 0, y: 50, width: 640, height: 22),
        withAttributes: [.font: NSFont.systemFont(ofSize: 14), .foregroundColor: soft, .paragraphStyle: para])
    ("If macOS won't open it: System Settings → Privacy & Security → “Open Anyway”" as NSString).draw(
        in: CGRect(x: 20, y: 280, width: 600, height: 18),
        withAttributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: soft, .paragraphStyle: para])
    ("Если macOS не даст открыть: Настройки → Конфиденциальность и безопасность → «Всё равно открыть»" as NSString).draw(
        in: CGRect(x: 20, y: 298, width: 600, height: 18),
        withAttributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: soft, .paragraphStyle: para])
    NSGraphicsContext.restoreGraphicsState()
    return ctx.makeImage()!
}

savePNG(renderDMGBackground(scale: 1), root.appendingPathComponent("Resources/dmg-background.png"))
savePNG(renderDMGBackground(scale: 2), root.appendingPathComponent("Resources/dmg-background@2x.png"))
print("✅ фон DMG")
