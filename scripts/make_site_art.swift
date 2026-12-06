// Иллюстрации FaceUnlock для страницы проекта на сайте (без текста — подходят для любого языка).
//   swift scripts/make_site_art.swift <папка-вывода>
// Результат: faceunlock-cover.png, faceunlock-steps.png, faceunlock-privacy.png (1600×1000).
import AppKit
import CoreGraphics
import Foundation

let outDir = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "site-art")
try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}
func gradient(_ c: [CGColor], _ l: [CGFloat]) -> CGGradient { CGGradient(colorsSpace: sRGB, colors: c as CFArray, locations: l)! }

let W = 800, H = 500, SCALE: CGFloat = 2
func canvas(_ draw: (CGContext) -> Void) -> CGImage {
    let ctx = CGContext(data: nil, width: Int(CGFloat(W) * SCALE), height: Int(CGFloat(H) * SCALE), bitsPerComponent: 8, bytesPerRow: 0,
                        space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.translateBy(x: 0, y: CGFloat(H) * SCALE); ctx.scaleBy(x: SCALE, y: -SCALE)
    ctx.setShouldAntialias(true); ctx.interpolationQuality = .high
    draw(ctx)
    return ctx.makeImage()!
}
func save(_ img: CGImage, _ name: String) {
    let url = outDir.appendingPathComponent(name)
    let d = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(d, img, nil); CGImageDestinationFinalize(d)
    print("✅", url.path)
}
func rr(_ r: CGRect, _ rad: CGFloat) -> CGPath { CGPath(roundedRect: r, cornerWidth: rad, cornerHeight: rad, transform: nil) }

/// Знак «открытый замок с лицом» (как на иконке). `open: false` — закрытый замок без лица.
func lockGlyph(_ ctx: CGContext, center c: CGPoint, size s: CGFloat, color: CGColor, open: Bool = true, face: Bool = true) {
    let u = s / 1000
    ctx.saveGState()
    ctx.translateBy(x: c.x - s / 2, y: c.y - s / 2)
    ctx.beginTransparencyLayer(auxiliaryInfo: nil)
    let cx = 500 * u, legDX = 155 * u, arcY = 420 * u
    let shackle = CGMutablePath()
    shackle.move(to: CGPoint(x: cx - legDX, y: 560 * u))
    shackle.addLine(to: CGPoint(x: cx - legDX, y: arcY))
    shackle.addArc(center: CGPoint(x: cx, y: arcY), radius: legDX, startAngle: .pi, endAngle: 0, clockwise: false)
    shackle.addLine(to: CGPoint(x: cx + legDX, y: open ? 418 * u : 560 * u))
    ctx.addPath(shackle); ctx.setStrokeColor(color); ctx.setLineWidth(78 * u); ctx.setLineCap(.round); ctx.strokePath()
    ctx.addPath(rr(CGRect(x: 235 * u, y: 520 * u, width: 530 * u, height: 400 * u), 110 * u))
    ctx.setFillColor(color); ctx.fillPath()
    ctx.setBlendMode(.destinationOut); ctx.setFillColor(rgb(0)); ctx.setStrokeColor(rgb(0))
    if face {
        for ex in [cx - 105 * u, cx + 105 * u] {
            ctx.addPath(rr(CGRect(x: ex - 27 * u, y: 625 * u, width: 54 * u, height: 92 * u), 27 * u)); ctx.fillPath()
        }
        ctx.addArc(center: CGPoint(x: cx, y: 735 * u), radius: 125 * u, startAngle: .pi * 0.18, endAngle: .pi * 0.82, clockwise: false)
        ctx.setLineWidth(46 * u); ctx.strokePath()
    } else {
        ctx.fillEllipse(in: CGRect(x: cx - 48 * u, y: 640 * u, width: 96 * u, height: 96 * u))
        ctx.fill(CGRect(x: cx - 22 * u, y: 700 * u, width: 44 * u, height: 110 * u))
    }
    ctx.endTransparencyLayer()
    ctx.restoreGState()
}

func scanArcs(_ ctx: CGContext, center c: CGPoint, radii: [CGFloat], color: CGColor, width: CGFloat) {
    ctx.setStrokeColor(color); ctx.setLineWidth(width); ctx.setLineCap(.round)
    for r in radii {
        for (a, b) in [(-0.85, -0.15), (0.15, 0.85)] as [(CGFloat, CGFloat)] {
            ctx.addArc(center: c, radius: r, startAngle: .pi * (1 + a), endAngle: .pi * (1 + b), clockwise: false); ctx.strokePath()
            ctx.addArc(center: c, radius: r, startAngle: .pi * a, endAngle: .pi * b, clockwise: false); ctx.strokePath()
        }
    }
}

// MARK: 1. Обложка: ноутбук, на экране — знак и «сканирование» с камеры.
save(canvas { ctx in
    ctx.drawLinearGradient(gradient([rgb(0x1B1F5E), rgb(0x2A2F9C), rgb(0x0E7C8A)], [0, 0.55, 1]), start: .zero, end: CGPoint(x: 800, y: 500), options: [])
    ctx.drawRadialGradient(gradient([rgb(0x10C2C8, 0.35), rgb(0x10C2C8, 0)], [0, 1]), startCenter: CGPoint(x: 400, y: 200), startRadius: 0,
                           endCenter: CGPoint(x: 400, y: 200), endRadius: 360, options: [])
    ctx.translateBy(x: 0, y: 42) // ноутбук по центру по вертикали
    // Ноутбук.
    let screen = CGRect(x: 190, y: 60, width: 420, height: 278)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: 24), blur: 50, color: rgb(0x050824, 0.55))
    ctx.addPath(rr(screen.insetBy(dx: -12, dy: -12), 22)); ctx.setFillColor(rgb(0x14172E)); ctx.fillPath()
    ctx.restoreGState()
    ctx.saveGState(); ctx.addPath(rr(screen, 10)); ctx.clip()
    ctx.drawLinearGradient(gradient([rgb(0x5B4BF5), rgb(0x2F6BEA), rgb(0x10C2C8)], [0, 0.55, 1]), start: CGPoint(x: screen.minX, y: screen.minY),
                           end: CGPoint(x: screen.maxX, y: screen.maxY), options: [])
    ctx.drawRadialGradient(gradient([rgb(0xFFFFFF, 0.25), rgb(0xFFFFFF, 0)], [0, 1]), startCenter: CGPoint(x: 330, y: 80), startRadius: 0,
                           endCenter: CGPoint(x: 330, y: 80), endRadius: 300, options: [])
    // Луч от камеры к лицу.
    ctx.move(to: CGPoint(x: 400, y: 52)); ctx.addLine(to: CGPoint(x: 300, y: 338)); ctx.addLine(to: CGPoint(x: 500, y: 338)); ctx.closePath()
    ctx.clip()
    ctx.drawLinearGradient(gradient([rgb(0xFFFFFF, 0.16), rgb(0xFFFFFF, 0)], [0, 1]), start: CGPoint(x: 400, y: 60), end: CGPoint(x: 400, y: 338), options: [])
    ctx.restoreGState()
    scanArcs(ctx, center: CGPoint(x: 400, y: 205), radii: [92, 118], color: rgb(0xFFFFFF, 0.45), width: 4)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: 8), blur: 18, color: rgb(0x0B1A5C, 0.4))
    lockGlyph(ctx, center: CGPoint(x: 400, y: 200), size: 170, color: rgb(0xFFFFFF))
    ctx.restoreGState()
    // Камера.
    ctx.setFillColor(rgb(0x10C2C8)); ctx.fillEllipse(in: CGRect(x: 396, y: 50, width: 8, height: 8))
    ctx.setFillColor(rgb(0x10C2C8, 0.3)); ctx.fillEllipse(in: CGRect(x: 390, y: 44, width: 20, height: 20))
    // Основание.
    let base = CGMutablePath()
    base.move(to: CGPoint(x: 150, y: 352)); base.addLine(to: CGPoint(x: 650, y: 352))
    base.addLine(to: CGPoint(x: 672, y: 372)); base.addQuadCurve(to: CGPoint(x: 660, y: 380), control: CGPoint(x: 674, y: 380))
    base.addLine(to: CGPoint(x: 140, y: 380)); base.addQuadCurve(to: CGPoint(x: 128, y: 372), control: CGPoint(x: 126, y: 380)); base.closeSubpath()
    ctx.saveGState(); ctx.addPath(base); ctx.clip()
    ctx.drawLinearGradient(gradient([rgb(0xC9CEE8), rgb(0x8E94BF)], [0, 1]), start: CGPoint(x: 0, y: 352), end: CGPoint(x: 0, y: 380), options: [])
    ctx.restoreGState()
    ctx.addPath(rr(CGRect(x: 360, y: 352, width: 80, height: 7), 3.5)); ctx.setFillColor(rgb(0x7A80AE)); ctx.fillPath()
    // Отметка «готово».
    let ok = CGPoint(x: 560, y: 110)
    ctx.saveGState(); ctx.setShadow(offset: CGSize(width: 0, height: 6), blur: 14, color: rgb(0x000000, 0.3))
    ctx.setFillColor(rgb(0x22C55E)); ctx.fillEllipse(in: CGRect(x: ok.x - 26, y: ok.y - 26, width: 52, height: 52)); ctx.restoreGState()
    ctx.setStrokeColor(rgb(0xFFFFFF)); ctx.setLineWidth(6); ctx.setLineCap(.round); ctx.setLineJoin(.round)
    ctx.move(to: CGPoint(x: ok.x - 11, y: ok.y + 1)); ctx.addLine(to: CGPoint(x: ok.x - 3, y: ok.y + 9)); ctx.addLine(to: CGPoint(x: ok.x + 12, y: ok.y - 8)); ctx.strokePath()
    // Отражение под ноутбуком.
    ctx.drawRadialGradient(gradient([rgb(0x000000, 0.25), rgb(0x000000, 0)], [0, 1]), startCenter: CGPoint(x: 400, y: 400), startRadius: 0,
                           endCenter: CGPoint(x: 400, y: 400), endRadius: 300, options: [])
}, "faceunlock-cover.png")

// MARK: 2. Три шага: экран заблокирован → лицо узнано → Mac открыт.
save(canvas { ctx in
    ctx.drawLinearGradient(gradient([rgb(0xF4F5FF), rgb(0xE3F6F7)], [0, 1]), start: .zero, end: CGPoint(x: 800, y: 500), options: [])
    let tiles: [(CGFloat, UInt32, UInt32)] = [(150, 0x5A607F, 0x2D3250), (400, 0x5B4BF5, 0x2F6BEA), (650, 0x2F6BEA, 0x10C2C8)]
    for (i, t) in tiles.enumerated() {
        let r = CGRect(x: t.0 - 95, y: 155, width: 190, height: 190)
        ctx.saveGState(); ctx.setShadow(offset: CGSize(width: 0, height: 18), blur: 34, color: rgb(0x1B1F5E, 0.28))
        ctx.addPath(rr(r, 46)); ctx.setFillColor(rgb(t.2)); ctx.fillPath(); ctx.restoreGState()
        ctx.saveGState(); ctx.addPath(rr(r, 46)); ctx.clip()
        ctx.drawLinearGradient(gradient([rgb(t.1), rgb(t.2)], [0, 1]), start: CGPoint(x: r.minX, y: r.minY), end: CGPoint(x: r.maxX, y: r.maxY), options: [])
        ctx.restoreGState()
        let c = CGPoint(x: r.midX, y: r.midY)
        switch i {
        case 0: lockGlyph(ctx, center: CGPoint(x: c.x, y: c.y - 4), size: 140, color: rgb(0xFFFFFF), open: false, face: false)
        case 1:
            // Лицо в рамке сканирования.
            scanArcs(ctx, center: c, radii: [70], color: rgb(0xFFFFFF, 0.55), width: 5)
            ctx.setStrokeColor(rgb(0xFFFFFF)); ctx.setLineWidth(7)
            ctx.strokeEllipse(in: CGRect(x: c.x - 44, y: c.y - 50, width: 88, height: 100))
            ctx.setFillColor(rgb(0xFFFFFF))
            ctx.fillEllipse(in: CGRect(x: c.x - 22, y: c.y - 16, width: 10, height: 14))
            ctx.fillEllipse(in: CGRect(x: c.x + 12, y: c.y - 16, width: 10, height: 14))
            ctx.setLineCap(.round); ctx.setLineWidth(6)
            ctx.addArc(center: CGPoint(x: c.x, y: c.y + 6), radius: 20, startAngle: .pi * 0.2, endAngle: .pi * 0.8, clockwise: false); ctx.strokePath()
            ctx.setStrokeColor(rgb(0x10C2C8)); ctx.setLineWidth(4)
            ctx.move(to: CGPoint(x: c.x - 62, y: c.y + 30)); ctx.addLine(to: CGPoint(x: c.x + 62, y: c.y + 30)); ctx.strokePath()
        default:
            lockGlyph(ctx, center: CGPoint(x: c.x, y: c.y - 4), size: 140, color: rgb(0xFFFFFF))
        }
        // Номер шага.
        let n = CGRect(x: r.minX - 14, y: r.minY - 14, width: 44, height: 44)
        ctx.setFillColor(rgb(0xFFFFFF)); ctx.fillEllipse(in: n)
        ctx.setStrokeColor(rgb(t.2)); ctx.setLineWidth(3); ctx.strokeEllipse(in: n.insetBy(dx: 1.5, dy: 1.5))
        let ns = NSGraphicsContext(cgContext: ctx, flipped: true)
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = ns
        let p = NSMutableParagraphStyle(); p.alignment = .center
        ("\(i + 1)" as NSString).draw(in: CGRect(x: n.minX, y: n.minY + 8, width: n.width, height: 30), withAttributes: [
            .font: NSFont.systemFont(ofSize: 22, weight: .heavy), .foregroundColor: NSColor(cgColor: rgb(t.2))!, .paragraphStyle: p])
        NSGraphicsContext.restoreGraphicsState()
    }
    // Стрелки между шагами.
    ctx.setStrokeColor(rgb(0x4B5BE8, 0.55)); ctx.setLineWidth(6); ctx.setLineCap(.round); ctx.setLineJoin(.round)
    for x in [275.0, 525.0] as [CGFloat] {
        ctx.setLineDash(phase: 0, lengths: [2, 13])
        ctx.move(to: CGPoint(x: x - 20, y: 250)); ctx.addLine(to: CGPoint(x: x + 14, y: 250)); ctx.strokePath()
        ctx.setLineDash(phase: 0, lengths: [])
        ctx.move(to: CGPoint(x: x + 6, y: 238)); ctx.addLine(to: CGPoint(x: x + 20, y: 250)); ctx.addLine(to: CGPoint(x: x + 6, y: 262)); ctx.strokePath()
    }
}, "faceunlock-steps.png")

// MARK: 3. Приватность: всё на устройстве, облако перечёркнуто.
save(canvas { ctx in
    ctx.drawLinearGradient(gradient([rgb(0x0F1240), rgb(0x1E2380), rgb(0x0B5F6B)], [0, 0.6, 1]), start: .zero, end: CGPoint(x: 800, y: 500), options: [])
    ctx.drawRadialGradient(gradient([rgb(0x5B4BF5, 0.45), rgb(0x5B4BF5, 0)], [0, 1]), startCenter: CGPoint(x: 330, y: 250), startRadius: 0,
                           endCenter: CGPoint(x: 330, y: 250), endRadius: 300, options: [])
    // Щит.
    let c = CGPoint(x: 330, y: 250)
    let shield = CGMutablePath()
    shield.move(to: CGPoint(x: c.x, y: c.y - 150))
    shield.addCurve(to: CGPoint(x: c.x + 125, y: c.y - 100), control1: CGPoint(x: c.x + 45, y: c.y - 118), control2: CGPoint(x: c.x + 90, y: c.y - 104))
    shield.addCurve(to: CGPoint(x: c.x, y: c.y + 160), control1: CGPoint(x: c.x + 130, y: c.y + 20), control2: CGPoint(x: c.x + 80, y: c.y + 120))
    shield.addCurve(to: CGPoint(x: c.x - 125, y: c.y - 100), control1: CGPoint(x: c.x - 80, y: c.y + 120), control2: CGPoint(x: c.x - 130, y: c.y + 20))
    shield.addCurve(to: CGPoint(x: c.x, y: c.y - 150), control1: CGPoint(x: c.x - 90, y: c.y - 104), control2: CGPoint(x: c.x - 45, y: c.y - 118))
    ctx.saveGState(); ctx.setShadow(offset: CGSize(width: 0, height: 20), blur: 40, color: rgb(0x000000, 0.45))
    ctx.addPath(shield); ctx.setFillColor(rgb(0x2F6BEA)); ctx.fillPath(); ctx.restoreGState()
    ctx.saveGState(); ctx.addPath(shield); ctx.clip()
    ctx.drawLinearGradient(gradient([rgb(0x5B4BF5), rgb(0x2F6BEA), rgb(0x10C2C8)], [0, 0.55, 1]), start: CGPoint(x: c.x - 125, y: c.y - 150),
                           end: CGPoint(x: c.x + 125, y: c.y + 160), options: [])
    ctx.restoreGState()
    ctx.addPath(shield); ctx.setStrokeColor(rgb(0xFFFFFF, 0.35)); ctx.setLineWidth(3); ctx.strokePath()
    lockGlyph(ctx, center: CGPoint(x: c.x, y: c.y - 4), size: 190, color: rgb(0xFFFFFF))
    // Облако, перечёркнутое.
    let k = CGPoint(x: 590, y: 225)
    let cloud = CGMutablePath()
    cloud.addEllipse(in: CGRect(x: k.x - 80, y: k.y - 10, width: 80, height: 66))
    cloud.addEllipse(in: CGRect(x: k.x - 48, y: k.y - 52, width: 100, height: 100))
    cloud.addEllipse(in: CGRect(x: k.x + 16, y: k.y - 18, width: 74, height: 74))
    cloud.addRect(CGRect(x: k.x - 46, y: k.y + 10, width: 100, height: 46))
    ctx.saveGState(); ctx.beginTransparencyLayer(auxiliaryInfo: nil)
    ctx.addPath(cloud); ctx.setFillColor(rgb(0xFFFFFF, 0.9)); ctx.fillPath()
    ctx.setBlendMode(.destinationOut)
    ctx.setStrokeColor(rgb(0)); ctx.setLineWidth(22); ctx.setLineCap(.round)
    ctx.move(to: CGPoint(x: k.x - 92, y: k.y - 70)); ctx.addLine(to: CGPoint(x: k.x + 100, y: k.y + 90)); ctx.strokePath()
    ctx.endTransparencyLayer(); ctx.restoreGState()
    ctx.setStrokeColor(rgb(0xFF6B6B)); ctx.setLineWidth(9); ctx.setLineCap(.round)
    ctx.move(to: CGPoint(x: k.x - 92, y: k.y - 70)); ctx.addLine(to: CGPoint(x: k.x + 100, y: k.y + 90)); ctx.strokePath()
    // Точки «сети», которые обрываются.
    ctx.setFillColor(rgb(0xFFFFFF, 0.35))
    for i in 0..<4 { ctx.fillEllipse(in: CGRect(x: 462 + CGFloat(i) * 9, y: 246, width: 5, height: 5)) }
}, "faceunlock-privacy.png")
