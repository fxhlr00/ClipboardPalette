import AppKit
import ClipboardCore

// MARK: - 配色

extension NSColor {
    // 主题蓝取自用户提供的色块（中心像素 #0098FF）。
    static let cpAccent = NSColor(srgbRed: 0.000, green: 0.596, blue: 0.998, alpha: 1)
    static let cpAccentBright = NSColor(srgbRed: 0.200, green: 0.700, blue: 1.000, alpha: 1)
    static let cpTextKind = NSColor(srgbRed: 0.173, green: 0.467, blue: 0.957, alpha: 1)
    static let cpLinkKind = NSColor(srgbRed: 0.063, green: 0.620, blue: 0.478, alpha: 1)
    static let cpCodeKind = NSColor(srgbRed: 0.545, green: 0.310, blue: 0.914, alpha: 1)
    static let cpImageKind = NSColor(srgbRed: 0.933, green: 0.463, blue: 0.157, alpha: 1)
    static let cpWarning = NSColor(srgbRed: 0.925, green: 0.514, blue: 0.075, alpha: 1)
    static let cpDanger = NSColor(srgbRed: 0.933, green: 0.294, blue: 0.333, alpha: 1)

    static func cpDynamic(light: NSColor, dark: NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        }
    }

    static let cpCard = cpDynamic(
        light: NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.78),
        dark: NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.060)
    )
    static let cpCardHover = cpDynamic(
        light: NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.98),
        dark: NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.095)
    )
    static let cpSearchFill = cpDynamic(
        light: NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.78),
        dark: NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.085)
    )
    static let cpChipFill = cpDynamic(
        light: NSColor(srgbRed: 0.12, green: 0.13, blue: 0.20, alpha: 0.055),
        dark: NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.080)
    )
    static let cpCodeWell = cpDynamic(
        light: NSColor(srgbRed: 0.15, green: 0.17, blue: 0.27, alpha: 0.055),
        dark: NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.065)
    )
    static let cpHairline = cpDynamic(
        light: NSColor(srgbRed: 0.10, green: 0.11, blue: 0.18, alpha: 0.075),
        dark: NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.085)
    )
}

extension ClipKind {
    var tintColor: NSColor {
        switch self {
        case .text: return .cpTextKind
        case .link: return .cpLinkKind
        case .code: return .cpCodeKind
        case .image: return .cpImageKind
        }
    }
}

// MARK: - 字体

enum CPFont {
    static func regular(_ size: CGFloat) -> NSFont { .systemFont(ofSize: size, weight: .regular) }
    static func medium(_ size: CGFloat) -> NSFont { .systemFont(ofSize: size, weight: .medium) }
    static func semibold(_ size: CGFloat) -> NSFont { .systemFont(ofSize: size, weight: .semibold) }
    static func bold(_ size: CGFloat) -> NSFont { .systemFont(ofSize: size, weight: .bold) }

    static func rounded(_ size: CGFloat, weight: NSFont.Weight) -> NSFont {
        let base = NSFont.systemFont(ofSize: size, weight: weight)
        guard let descriptor = base.fontDescriptor.withDesign(.rounded),
              let font = NSFont(descriptor: descriptor, size: size) else { return base }
        return font
    }

    static func mono(_ size: CGFloat, weight: NSFont.Weight = .regular) -> NSFont {
        .monospacedSystemFont(ofSize: size, weight: weight)
    }
}

// MARK: - 通用工具

func cpSymbol(named name: String, pointSize: CGFloat, weight: NSFont.Weight, color: NSColor? = nil) -> NSImage? {
    guard let base = NSImage(systemSymbolName: name, accessibilityDescription: nil) else { return nil }
    guard let color else { return base }
    let configuration = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
        .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
    return base.withSymbolConfiguration(configuration)
}

func cpTextWidth(_ string: String, font: NSFont, kern: CGFloat = 0) -> CGFloat {
    var attributes: [NSAttributedString.Key: Any] = [.font: font]
    if kern != 0 { attributes[.kern] = kern }
    return ceil((string as NSString).size(withAttributes: attributes).width)
}

func cpLineHeight(for font: NSFont) -> CGFloat {
    ceil(font.ascender - font.descender + font.leading)
}

func cpParagraphStyle(lineSpacing: CGFloat = 0,
                      lineBreakMode: NSLineBreakMode = .byWordWrapping,
                      alignment: NSTextAlignment = .left) -> NSParagraphStyle {
    let style = NSMutableParagraphStyle()
    style.lineSpacing = lineSpacing
    style.lineBreakMode = lineBreakMode
    style.alignment = alignment
    return style
}

extension NSView {
    func cpResolveLayerColors(_ body: () -> Void) {
        effectiveAppearance.performAsCurrentDrawingAppearance(body)
    }
}

enum CPTimeFormat {
    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日"
        return formatter
    }()

    private static let yearFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy年M月d日"
        return formatter
    }()

    static func relative(_ date: Date, now: Date = Date()) -> String {
        let interval = max(0, now.timeIntervalSince(date))
        if interval < 45 { return "刚刚" }
        if interval < 3600 { return "\(max(1, Int(interval / 60))) 分钟前" }
        if interval < 86_400 { return "\(Int(interval / 3600)) 小时前" }

        let calendar = Calendar.current
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(date, inSameDayAs: yesterday) {
            return "昨天 " + timeFormatter.string(from: date)
        }
        if interval < 86_400 * 7 {
            return "\(Int(interval / 86_400)) 天前"
        }
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        return (sameYear ? dateFormatter : yearFormatter).string(from: date)
    }
}
