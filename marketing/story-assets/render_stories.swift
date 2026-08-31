import AppKit

let canvas = NSSize(width: 1080, height: 1920)
let root = URL(fileURLWithPath: "/Users/dakshdesai/Documents/New project/SpendWise")
let output = root.appendingPathComponent("marketing/story-assets/final")
let iconURL = root.appendingPathComponent("ios/App/App/Assets.xcassets/AppIcon.appiconset/AppIcon-512@2x.png")
let nativeURL = root.appendingPathComponent("marketing/story-assets/source/native-authenticated-home.png")
let smartAddURL = root.appendingPathComponent("marketing/story-assets/source/native-smart-add.png")

try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(
        red: CGFloat((hex >> 16) & 0xff) / 255,
        green: CGFloat((hex >> 8) & 0xff) / 255,
        blue: CGFloat(hex & 0xff) / 255,
        alpha: alpha
    )
}

let ink = color(0x05080D)
let panel = color(0x0D1420)
let panelRaised = color(0x111C2B)
let cream = color(0xF5F1E8)
let muted = color(0x96A3B5)
let blue = color(0x258BFF)
let teal = color(0x24D2A4)
let amber = color(0xFFB548)

func font(_ size: CGFloat, weight: NSFont.Weight = .regular, rounded: Bool = false) -> NSFont {
    if rounded, let candidate = NSFont(name: weight == .bold ? "SFProRounded-Bold" : "SFProRounded-Semibold", size: size) {
        return candidate
    }
    if let candidate = NSFont(name: weight == .bold ? "AvenirNext-Bold" : "AvenirNext-DemiBold", size: size) {
        return candidate
    }
    return NSFont.systemFont(ofSize: size, weight: weight)
}

func rounded(_ rect: NSRect, radius: CGFloat, fill: NSColor, stroke: NSColor? = nil, line: CGFloat = 1) {
    let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
    fill.setFill()
    path.fill()
    if let stroke {
        stroke.setStroke()
        path.lineWidth = line
        path.stroke()
    }
}

func circle(_ rect: NSRect, fill: NSColor) {
    fill.setFill()
    NSBezierPath(ovalIn: rect).fill()
}

func text(
    _ value: String,
    in rect: NSRect,
    size: CGFloat,
    color: NSColor = cream,
    weight: NSFont.Weight = .regular,
    alignment: NSTextAlignment = .left,
    spacing: CGFloat = 0,
    lineHeight: CGFloat? = nil,
    roundedFont: Bool = false
) {
    let paragraph = NSMutableParagraphStyle()
    paragraph.alignment = alignment
    paragraph.lineBreakMode = .byWordWrapping
    if let lineHeight {
        paragraph.minimumLineHeight = lineHeight
        paragraph.maximumLineHeight = lineHeight
    }
    let attributes: [NSAttributedString.Key: Any] = [
        .font: font(size, weight: weight, rounded: roundedFont),
        .foregroundColor: color,
        .paragraphStyle: paragraph,
        .kern: spacing
    ]
    NSString(string: value).draw(with: rect, options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attributes)
}

func header(_ number: String, title: String) {
    text("SPENDWISE", in: NSRect(x: 84, y: 1770, width: 500, height: 50), size: 25, color: muted, weight: .bold, spacing: 4)
    text(number, in: NSRect(x: 866, y: 1770, width: 130, height: 50), size: 25, color: muted, weight: .bold, alignment: .right, spacing: 2)
    text(title, in: NSRect(x: 84, y: 1690, width: 850, height: 54), size: 31, color: blue, weight: .bold, spacing: 0.8)
}

func backdrop(accent: NSColor = blue) {
    let gradient = NSGradient(colors: [color(0x07111B), ink, color(0x07090E)])!
    gradient.draw(in: NSRect(origin: .zero, size: canvas), angle: -78)

    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = accent.withAlphaComponent(0.24)
    shadow.shadowBlurRadius = 150
    shadow.shadowOffset = .zero
    shadow.set()
    circle(NSRect(x: 730, y: 1440, width: 280, height: 280), fill: accent.withAlphaComponent(0.17))
    NSGraphicsContext.restoreGraphicsState()

    for index in 0..<8 {
        let x = 84 + CGFloat(index) * 130
        let line = NSBezierPath()
        line.move(to: NSPoint(x: x, y: 120))
        line.line(to: NSPoint(x: x, y: 1800))
        color(0xFFFFFF, 0.018).setStroke()
        line.lineWidth = 1
        line.stroke()
    }
}

func drawIcon(in rect: NSRect) {
    guard let image = NSImage(contentsOf: iconURL) else { return }
    rounded(NSRect(x: rect.minX - 4, y: rect.minY - 4, width: rect.width + 8, height: rect.height + 8), radius: rect.width * 0.28, fill: color(0xFFFFFF, 0.14))
    let clip = NSBezierPath(roundedRect: rect, xRadius: rect.width * 0.25, yRadius: rect.width * 0.25)
    NSGraphicsContext.saveGraphicsState()
    clip.addClip()
    image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
    NSGraphicsContext.restoreGraphicsState()
}

func drawPhone(imageURL: URL, in rect: NSRect, lightShell: Bool = false) {
    guard let image = NSImage(contentsOf: imageURL) else { return }
    NSGraphicsContext.saveGraphicsState()
    let phoneShadow = NSShadow()
    phoneShadow.shadowColor = color(0x00152A, 0.30)
    phoneShadow.shadowBlurRadius = 48
    phoneShadow.shadowOffset = NSSize(width: 0, height: -16)
    phoneShadow.set()
    rounded(
        NSRect(x: rect.minX - 14, y: rect.minY - 14, width: rect.width + 28, height: rect.height + 28),
        radius: rect.width * 0.15,
        fill: lightShell ? color(0xE4E9EF) : color(0x05080D)
    )
    NSGraphicsContext.restoreGraphicsState()
    let screenPath = NSBezierPath(
        roundedRect: rect,
        xRadius: rect.width * 0.12,
        yRadius: rect.width * 0.12
    )
    NSGraphicsContext.saveGraphicsState()
    screenPath.addClip()
    image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
    NSGraphicsContext.restoreGraphicsState()
}

func drawBottomMark(_ copy: String = "Know where it goes.") {
    drawIcon(in: NSRect(x: 84, y: 93, width: 68, height: 68))
    text(copy, in: NSRect(x: 176, y: 105, width: 700, height: 45), size: 27, color: cream, weight: .bold)
}

func save(_ name: String, drawing: () -> Void) throws {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: Int(canvas.width),
        pixelsHigh: Int(canvas.height),
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else { throw NSError(domain: "StoryRenderer", code: 1) }
    rep.size = canvas
    guard let context = NSGraphicsContext(bitmapImageRep: rep) else { throw NSError(domain: "StoryRenderer", code: 2) }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    drawing()
    context.flushGraphics()
    NSGraphicsContext.restoreGraphicsState()
    guard let data = rep.representation(using: .png, properties: [:]) else { throw NSError(domain: "StoryRenderer", code: 3) }
    try data.write(to: output.appendingPathComponent(name))
}

try save("01-one-money-app.png") {
    backdrop(accent: teal)
    header("01 / 04", title: "ONE MONEY APP")

    text("Your money life\nshould not feel split.", in: NSRect(x: 84, y: 1245, width: 900, height: 360), size: 91, color: cream, weight: .bold, spacing: -2.2, lineHeight: 105, roundedFont: true)
    text("Track everyday spending. Plan what comes next. Settle fairly with friends.", in: NSRect(x: 88, y: 1050, width: 835, height: 145), size: 38, color: muted, weight: .regular, lineHeight: 52)

    let cardY: CGFloat = 650
    let cardW: CGFloat = 276
    let labels = [("01", "TRACK", blue), ("02", "PLAN", teal), ("03", "SPLIT", amber)]
    for (index, item) in labels.enumerated() {
        let x = 84 + CGFloat(index) * 302
        rounded(NSRect(x: x, y: cardY, width: cardW, height: 250), radius: 38, fill: panel, stroke: item.2.withAlphaComponent(0.28), line: 2)
        circle(NSRect(x: x + 28, y: cardY + 158, width: 54, height: 54), fill: item.2.withAlphaComponent(0.16))
        text(item.0, in: NSRect(x: x + 28, y: cardY + 169, width: 54, height: 34), size: 19, color: item.2, weight: .bold, alignment: .center)
        text(item.1, in: NSRect(x: x + 28, y: cardY + 70, width: 220, height: 54), size: 31, color: cream, weight: .bold, spacing: 1.5)
    }

    text("Built for real life, not perfect spreadsheets.", in: NSRect(x: 84, y: 390, width: 850, height: 65), size: 35, color: cream, weight: .bold)
    drawBottomMark()
}

try save("02-smart-add.png") {
    backdrop(accent: blue)
    header("02 / 04", title: "SMART EXPENSES")

    text("Type it like\nyou say it.", in: NSRect(x: 84, y: 1380, width: 850, height: 245), size: 92, color: cream, weight: .bold, spacing: -1.8, lineHeight: 105, roundedFont: true)
    text("SpendWise turns everyday language into a clean expense.", in: NSRect(x: 88, y: 1240, width: 820, height: 105), size: 35, color: muted, lineHeight: 48)

    drawPhone(imageURL: smartAddURL, in: NSRect(x: 560, y: 265, width: 390, height: 848), lightShell: true)

    rounded(NSRect(x: 84, y: 880, width: 410, height: 148), radius: 34, fill: panelRaised, stroke: blue.withAlphaComponent(0.25), line: 2)
    text("chai 20 daily", in: NSRect(x: 116, y: 944, width: 346, height: 45), size: 31, color: cream, weight: .bold)
    text("Food · ₹20 · repeats", in: NSRect(x: 116, y: 902, width: 346, height: 38), size: 24, color: teal, weight: .bold)

    text("Merchant", in: NSRect(x: 84, y: 720, width: 330, height: 38), size: 23, color: muted, weight: .bold, spacing: 1.3)
    text("Amount", in: NSRect(x: 84, y: 620, width: 330, height: 38), size: 23, color: muted, weight: .bold, spacing: 1.3)
    text("Date", in: NSRect(x: 84, y: 520, width: 330, height: 38), size: 23, color: muted, weight: .bold, spacing: 1.3)
    text("Category", in: NSRect(x: 84, y: 420, width: 330, height: 38), size: 23, color: muted, weight: .bold, spacing: 1.3)

    for y in [733, 633, 533, 433] as [CGFloat] {
        circle(NSRect(x: 455, y: y, width: 18, height: 18), fill: teal)
    }

    drawBottomMark("Fast enough to use every day.")
}

try save("03-split-clearly.png") {
    backdrop(accent: amber)
    header("03 / 04", title: "SPLIT WITHOUT DOUBT")

    text("Every balance\nshould explain itself.", in: NSRect(x: 84, y: 1365, width: 920, height: 260), size: 82, color: cream, weight: .bold, spacing: -1.5, lineHeight: 96, roundedFont: true)
    text("See who paid, who owes and exactly why.", in: NSRect(x: 88, y: 1230, width: 840, height: 70), size: 36, color: muted, lineHeight: 48)

    rounded(NSRect(x: 84, y: 645, width: 912, height: 465), radius: 44, fill: panelRaised, stroke: amber.withAlphaComponent(0.28), line: 2)
    text("DINNER", in: NSRect(x: 128, y: 1015, width: 300, height: 40), size: 22, color: amber, weight: .bold, spacing: 2.2)
    text("₹800", in: NSRect(x: 128, y: 920, width: 380, height: 88), size: 68, color: cream, weight: .bold, roundedFont: true)
    text("Paid by you", in: NSRect(x: 128, y: 870, width: 380, height: 42), size: 27, color: muted)

    rounded(NSRect(x: 640, y: 920, width: 290, height: 88), radius: 26, fill: amber.withAlphaComponent(0.12))
    text("₹400 EACH", in: NSRect(x: 670, y: 944, width: 230, height: 42), size: 26, color: amber, weight: .bold, alignment: .center, spacing: 1.2)

    color(0xFFFFFF, 0.08).setFill()
    NSRect(x: 128, y: 840, width: 824, height: 2).fill()
    let people = [("YOU", "Paid ₹800", blue), ("NEIL", "Owes you ₹400", teal)]
    for (index, person) in people.enumerated() {
        let y = 770 - CGFloat(index) * 92
        circle(NSRect(x: 128, y: y, width: 58, height: 58), fill: person.2.withAlphaComponent(0.17))
        text(String(person.0.prefix(1)), in: NSRect(x: 128, y: y + 12, width: 58, height: 34), size: 22, color: person.2, weight: .bold, alignment: .center)
        text(person.0, in: NSRect(x: 212, y: y + 28, width: 210, height: 34), size: 21, color: muted, weight: .bold, spacing: 1.5)
        text(person.1, in: NSRect(x: 420, y: y + 18, width: 510, height: 44), size: 29, color: cream, weight: .bold, alignment: .right)
    }

    text("Shared trips. Group dinners. Multiple currencies. One clear history.", in: NSRect(x: 84, y: 430, width: 880, height: 120), size: 34, color: cream, weight: .bold, lineHeight: 47)
    drawBottomMark("Split fairly. Settle confidently.")
}

try save("04-testflight.png") {
    let gradient = NSGradient(colors: [color(0xF7F2E8), color(0xEAF4F1), color(0xDDEBFA)])!
    gradient.draw(in: NSRect(origin: .zero, size: canvas), angle: -62)

    text("SPENDWISE", in: NSRect(x: 84, y: 1770, width: 500, height: 50), size: 25, color: color(0x536273), weight: .bold, spacing: 4)
    text("04 / 04", in: NSRect(x: 866, y: 1770, width: 130, height: 50), size: 25, color: color(0x536273), weight: .bold, alignment: .right, spacing: 2)
    text("NOW ON TESTFLIGHT", in: NSRect(x: 84, y: 1690, width: 850, height: 54), size: 31, color: color(0x0876E8), weight: .bold, spacing: 0.8)

    text("Help shape\nSpendWise.", in: NSRect(x: 84, y: 1355, width: 880, height: 250), size: 93, color: color(0x09101A), weight: .bold, spacing: -2, lineHeight: 104, roundedFont: true)
    text("The iPhone beta is open. Try it, break it and tell us what should be better.", in: NSRect(x: 88, y: 1195, width: 830, height: 125), size: 36, color: color(0x536273), lineHeight: 49)

    let phone = NSRect(x: 566, y: 322, width: 380, height: 827)
    drawPhone(imageURL: nativeURL, in: phone, lightShell: true)

    rounded(NSRect(x: 84, y: 825, width: 400, height: 122), radius: 34, fill: color(0x0A84FF))
    text("TEST THE BETA", in: NSRect(x: 120, y: 861, width: 328, height: 48), size: 29, color: .white, weight: .bold, alignment: .center, spacing: 1.5)
    text("Add the link sticker here", in: NSRect(x: 103, y: 773, width: 360, height: 38), size: 24, color: color(0x536273), weight: .bold, alignment: .center)

    drawIcon(in: NSRect(x: 84, y: 425, width: 118, height: 118))
    text("SpendWise", in: NSRect(x: 230, y: 484, width: 310, height: 54), size: 39, color: color(0x09101A), weight: .bold)
    text("Know where it goes.", in: NSRect(x: 230, y: 437, width: 310, height: 40), size: 27, color: color(0x536273), weight: .bold)

    text("testflight.apple.com/join/9CQq8dRA", in: NSRect(x: 84, y: 115, width: 912, height: 44), size: 25, color: color(0x536273), weight: .bold, alignment: .center)
}

print("Rendered stories to \(output.path)")
