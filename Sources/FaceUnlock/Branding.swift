import AppKit

/// Фирменная графика в коде: значок для строки меню (шаблонный — сам подстраивается под
/// светлую/тёмную тему) и окно «О программе».
enum Branding {
    static var version: String {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        return b.isEmpty ? v : "\(v) (\(b))"
    }

    /// Открытый замок с лицом — тот же знак, что на иконке приложения.
    /// `state`: обычный / приостановлен (перечёркнутый) — для понятного статуса в строке меню.
    static func menuBarImage(disabled: Bool = false) -> NSImage {
        let img = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.setStrokeColor(NSColor.black.cgColor)
            ctx.setFillColor(NSColor.black.cgColor)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)

            // Дужка (открытая).
            ctx.setLineWidth(1.6)
            ctx.move(to: CGPoint(x: 6, y: 9))
            ctx.addLine(to: CGPoint(x: 6, y: 5.5))
            ctx.addArc(center: CGPoint(x: 9, y: 5.5), radius: 3, startAngle: .pi, endAngle: 0, clockwise: false)
            ctx.addLine(to: CGPoint(x: 12, y: 6.6))
            ctx.strokePath()

            // Корпус — контур.
            let body = CGRect(x: 3.6, y: 8.6, width: 10.8, height: 8.2)
            ctx.setLineWidth(1.4)
            ctx.addPath(CGPath(roundedRect: body, cornerWidth: 2.4, cornerHeight: 2.4, transform: nil))
            ctx.strokePath()

            // Лицо.
            ctx.fillEllipse(in: CGRect(x: 6.6, y: 10.9, width: 1.3, height: 1.8))
            ctx.fillEllipse(in: CGRect(x: 10.1, y: 10.9, width: 1.3, height: 1.8))
            ctx.setLineWidth(1.1)
            ctx.addArc(center: CGPoint(x: 9, y: 12.4), radius: 2.3, startAngle: .pi * 0.2, endAngle: .pi * 0.8, clockwise: false)
            ctx.strokePath()

            if disabled {
                ctx.setLineWidth(1.6)
                ctx.move(to: CGPoint(x: 2, y: 2)); ctx.addLine(to: CGPoint(x: 16, y: 16))
                ctx.strokePath()
            }
            return true
        }
        img.isTemplate = true
        img.accessibilityDescription = "FaceUnlock"
        return img
    }

    @MainActor
    static func showAbout() {
        let credits = NSMutableAttributedString()
        let body: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor]
        credits.append(NSAttributedString(string: L("""
        Разблокировка Mac взглядом.
        Всё работает локально: снимки лица не сохраняются, в сеть ничего не отправляется.

        Это удобство, а не замена Touch ID: обычная камера не видит глубину.
        Модель распознавания — ArcFace (InsightFace), только для некоммерческого использования.
        """, """
        Unlock your Mac at a glance.
        Everything runs locally: face images are never saved and nothing is sent over the network.

        This is a convenience, not a Touch ID replacement: a regular camera can't see depth.
        Recognition model: ArcFace (InsightFace), for non-commercial use only.
        """), attributes: body))
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: "FaceUnlock",
            .applicationVersion: version,
            .version: "",
            .credits: credits,
        ])
    }
}
