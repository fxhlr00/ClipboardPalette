import Foundation
import CryptoKit

// MARK: - 类型

public enum ClipKind: String, Codable, CaseIterable {
    case text
    case link
    case code
    case image

    public var title: String {
        switch self {
        case .text: return "文本"
        case .link: return "链接"
        case .code: return "代码"
        case .image: return "图片"
        }
    }

    public var searchKeywords: String {
        switch self {
        case .text: return "文本 文字 text"
        case .link: return "链接 网址 网页 link url"
        case .code: return "代码 片段 code snippet"
        case .image: return "图片 截图 图像 照片 image screenshot"
        }
    }

    public var symbolName: String {
        switch self {
        case .text: return "text.alignleft"
        case .link: return "link"
        case .code: return "curlybraces"
        case .image: return "photo"
        }
    }
}

public enum ClipFilter: String, CaseIterable, Identifiable {
    case quickReply
    case text
    case image
    case link
    case code

    public var id: String { rawValue }

    public init(kind: ClipKind) {
        switch kind {
        case .text: self = .text
        case .link: self = .link
        case .code: self = .code
        case .image: self = .image
        }
    }

    public var title: String {
        switch self {
        case .quickReply: return "快捷回复"
        case .text: return "文本"
        case .image: return "图片"
        case .link: return "链接"
        case .code: return "代码"
        }
    }

    public var shortcutKey: String? {
        switch self {
        case .text: return "1"
        case .image: return "2"
        case .link: return "3"
        case .code: return "4"
        case .quickReply: return nil
        }
    }

    public init?(shortcutKey: String) {
        guard let match = Self.allCases.first(where: { $0.shortcutKey == shortcutKey }) else { return nil }
        self = match
    }

    public func matches(_ item: ClipItem) -> Bool {
        if item.isQuickReply {
            return self == .quickReply
        }
        switch self {
        case .quickReply: return false
        case .text: return item.kind == .text
        case .link: return item.kind == .link
        case .code: return item.kind == .code
        case .image: return item.kind == .image
        }
    }
}

// MARK: - 数据模型

public struct ClipItem: Identifiable, Codable, Equatable {
    public let id: UUID
    public var kind: ClipKind
    public var text: String?
    public var imageFileName: String?
    public var fingerprint: String
    public var createdAt: Date
    public var lastUsedAt: Date
    public var sourceApp: String?
    public var pixelWidth: Int?
    public var pixelHeight: Int?
    public var isQuickReply: Bool
    public var customTag: String?
    public var quickParts: [QuickReplyPart]?

    public init(id: UUID = UUID(),
                kind: ClipKind,
                text: String? = nil,
                imageFileName: String? = nil,
                fingerprint: String = UUID().uuidString,
                createdAt: Date = Date(),
                lastUsedAt: Date = Date(),
                sourceApp: String? = nil,
                pixelWidth: Int? = nil,
                pixelHeight: Int? = nil,
                isQuickReply: Bool = false,
                customTag: String? = nil,
                quickParts: [QuickReplyPart]? = nil) {
        self.id = id
        self.kind = kind
        self.text = text
        self.imageFileName = imageFileName
        self.fingerprint = fingerprint
        self.createdAt = createdAt
        self.lastUsedAt = lastUsedAt
        self.sourceApp = sourceApp
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.isQuickReply = isQuickReply
        self.customTag = customTag
        self.quickParts = quickParts
    }

    private enum CodingKeys: String, CodingKey {
        case id, kind, text, imageFileName, fingerprint, createdAt, lastUsedAt, sourceApp, pixelWidth, pixelHeight, isQuickReply, customTag, quickParts
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        kind = try container.decode(ClipKind.self, forKey: .kind)
        text = try container.decodeIfPresent(String.self, forKey: .text)
        imageFileName = try container.decodeIfPresent(String.self, forKey: .imageFileName)
        fingerprint = try container.decode(String.self, forKey: .fingerprint)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        lastUsedAt = try container.decode(Date.self, forKey: .lastUsedAt)
        sourceApp = try container.decodeIfPresent(String.self, forKey: .sourceApp)
        pixelWidth = try container.decodeIfPresent(Int.self, forKey: .pixelWidth)
        pixelHeight = try container.decodeIfPresent(Int.self, forKey: .pixelHeight)
        isQuickReply = try container.decodeIfPresent(Bool.self, forKey: .isQuickReply) ?? false
        customTag = try container.decodeIfPresent(String.self, forKey: .customTag)
        quickParts = try container.decodeIfPresent([QuickReplyPart].self, forKey: .quickParts)
    }

    public var searchableText: String {
        var parts: [String] = [kind.title, kind.searchKeywords]
        if let text, !text.isEmpty { parts.append(text) }
        if let sourceApp, !sourceApp.isEmpty { parts.append(sourceApp) }
        if let customTag, !customTag.isEmpty { parts.append(customTag) }
        return ClipSearch.normalize(parts.joined(separator: " "))
    }

    /// 该条记录直接引用的全部图片文件名（包含混合快捷回复片段里的多图）。
    public var referencedImageFileNames: Set<String> {
        var names = Set<String>()
        if let imageFileName, !imageFileName.isEmpty { names.insert(imageFileName) }
        for part in quickParts ?? [] {
            if let name = part.imageFileName, !name.isEmpty { names.insert(name) }
        }
        return names
    }

    /// 快捷回复的有序片段列表；旧数据没有 quickParts 时回退到单条文字或单图。
    public var resolvedQuickParts: [QuickReplyPart] {
        if let quickParts, !quickParts.isEmpty { return quickParts }
        if kind == .image, let imageFileName, !imageFileName.isEmpty {
            return [QuickReplyPart(isImage: true, imageFileName: imageFileName)]
        }
        if let text, !text.isEmpty {
            return [QuickReplyPart(isImage: false, text: text)]
        }
        return []
    }

    public var customTagOrNil: String? {
        guard let tag = customTag?.trimmingCharacters(in: .whitespacesAndNewlines), !tag.isEmpty else { return nil }
        return tag
    }

    public var accessibilitySnippet: String {
        switch kind {
        case .image:
            if let pixelWidth, let pixelHeight {
                return "\(pixelWidth) 乘 \(pixelHeight) 像素的图片"
            }
            return "图片"
        case .link, .text, .code:
            let raw = (text ?? "").replacingOccurrences(of: "\n", with: " ")
            return raw.count > 60 ? String(raw.prefix(60)) + "…" : raw
        }
    }
}

/// 快捷回复中的一个有序片段（文字/链接文本 或 图片）。
public struct QuickReplyPart: Codable, Equatable {
    public var isImage: Bool
    public var text: String?
    public var imageFileName: String?

    public init(isImage: Bool, text: String? = nil, imageFileName: String? = nil) {
        self.isImage = isImage
        self.text = text
        self.imageFileName = imageFileName
    }
}

/// 创建或更新快捷回复时传入的片段内容（图片以 PNG 数据传入）。
public enum QuickReplyDraft: Equatable {
    case text(String)
    case image(Data)
}

public struct ClipboardPayload: Equatable {
    public var kind: ClipKind
    public var text: String?
    public var imageData: Data?
    public var fingerprint: String
    public var sourceApp: String?

    public init(kind: ClipKind,
                text: String? = nil,
                imageData: Data? = nil,
                fingerprint: String,
                sourceApp: String? = nil) {
        self.kind = kind
        self.text = text
        self.imageData = imageData
        self.fingerprint = fingerprint
        self.sourceApp = sourceApp
    }

    public static func text(_ text: String, sourceApp: String?) -> ClipboardPayload {
        ClipboardPayload(
            kind: ClipClassifier.classify(text),
            text: text,
            imageData: nil,
            fingerprint: ClipClassifier.fingerprint(for: text),
            sourceApp: sourceApp
        )
    }

    public static func image(_ data: Data, sourceApp: String?) -> ClipboardPayload {
        ClipboardPayload(
            kind: .image,
            text: nil,
            imageData: data,
            fingerprint: ClipClassifier.fingerprint(forImage: data),
            sourceApp: sourceApp
        )
    }
}

// MARK: - 搜索

public enum ClipSearch {
    public static func normalize(_ text: String) -> String {
        text
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                     locale: Locale(identifier: "zh_CN"))
            .lowercased()
    }

    public static func terms(from query: String) -> [String] {
        normalize(query)
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)
    }
}

// MARK: - 自动分类

public enum ClipClassifier {
    public static func classify(_ text: String) -> ClipKind {
        if isLink(text) { return .link }
        if isCode(text) { return .code }
        return .text
    }

    /// 把链接文本规范化为可打开的 http/https URL；无法识别时返回 nil。
    public static func webURL(from text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.contains(where: { $0.isWhitespace }),
              trimmed.count <= 2048 else { return nil }

        let candidate = trimmed.lowercased().hasPrefix("www.") ? "https://" + trimmed : trimmed
        guard let url = URL(string: candidate),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host,
              !host.isEmpty else { return nil }
        return url
    }

    public static func isLink(_ text: String) -> Bool {
        webURL(from: text) != nil
    }

    private static let strongPrefixes: [String] = [
        "import ", "#include", "#import", "return ", "const ", "let ", "var ",
        "SELECT ", "INSERT INTO ", "UPDATE ", "DELETE FROM ", "CREATE TABLE ",
        "<?xml", "<!DOCTYPE", "public ", "private ", "static ", "async "
    ]

    private static let cLikePrefixes: [String] = [
        "function ", "func ", "def ", "class ", "struct ", "enum ", "interface ", "type "
    ]

    private static let shellCommands: Set<String> = [
        "git", "npm", "pnpm", "yarn", "npx", "brew", "curl", "wget", "cd", "ls", "mkdir",
        "rm", "cp", "mv", "python", "python3", "pip", "docker", "kubectl", "ssh", "chmod",
        "grep", "cat", "echo", "sed", "awk", "tar", "zip", "unzip", "open", "defaults"
    ]

    public static func isCode(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }

        if (trimmed.hasPrefix("{") && trimmed.hasSuffix("}")) ||
            (trimmed.hasPrefix("[") && trimmed.hasSuffix("]")) {
            if let data = trimmed.data(using: .utf8),
               (try? JSONSerialization.jsonObject(with: data)) != nil {
                return true
            }
        }

        let rawLines = trimmed.components(separatedBy: .newlines)
        let nonEmptyRawLines = rawLines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        let lines = nonEmptyRawLines.map { $0.trimmingCharacters(in: .whitespaces) }

        if lines.count == 1 {
            return isSingleLineCode(lines[0])
        }

        let structuralLines = lines.filter {
            $0.hasSuffix("{") || $0.hasSuffix("}") || $0.hasSuffix(";") || $0.hasSuffix("=>")
        }.count
        let prefixedLines = lines.filter { hasStrongCodePrefix($0) || hasCLikePrefix($0) }.count
        let tagLines = lines.filter { $0.hasPrefix("<") && $0.hasSuffix(">") }.count
        let indentedLines = nonEmptyRawLines.filter { $0.hasPrefix(" ") || $0.hasPrefix("\t") }.count
        let commentOrShell = lines.filter {
            $0.hasPrefix("//") || $0.hasPrefix("/*") || $0.hasPrefix("* ") ||
            $0.hasPrefix("<!--") || $0.hasPrefix("$ ") || $0.hasPrefix("sudo ") ||
            $0.hasPrefix("./") || $0.hasPrefix("#!/")
        }.count
        let declarationLines = lines.filter { isDeclarationLine($0) }.count
        let callLikeLines = lines.filter {
            guard $0.hasSuffix(")"),
                  let open = $0.firstIndex(of: "("),
                  open > $0.startIndex else { return false }
            let head = String($0[..<open]).trimmingCharacters(in: .whitespaces)
            return !head.isEmpty && head.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "." }
        }.count

        if structuralLines >= 2 { return true }
        if prefixedLines >= 2 { return true }
        if tagLines >= 2 { return true }
        if commentOrShell >= 2 { return true }
        if declarationLines >= 1 &&
            (callLikeLines >= 1 || commentOrShell >= 1 || structuralLines >= 1 || indentedLines >= 1) {
            return true
        }
        if indentedLines >= 2 && structuralLines >= 1 { return true }
        if prefixedLines >= 1 && (trimmed.contains("{") || trimmed.contains(";")) { return true }
        if commentOrShell >= 1 && structuralLines >= 1 { return true }
        return false
    }

    private static func isDeclarationLine(_ line: String) -> Bool {
        if line.hasPrefix("let ") || line.hasPrefix("var ") || line.hasPrefix("const ") {
            return line.contains("=") || line.contains(":")
        }
        for prefix in ["func ", "def ", "function "] where line.hasPrefix(prefix) {
            let rest = line.dropFirst(prefix.count)
            guard let first = rest.first, first.isLetter || first == "_" else { continue }
            return line.contains("(")
        }
        return false
    }

    private static func isSingleLineCode(_ line: String) -> Bool {
        if line.hasPrefix("$ ") || line.hasPrefix("sudo ") || line.hasPrefix("./") || line.hasPrefix("#!/") {
            return true
        }
        if line.hasPrefix("import ") || line.hasPrefix("#include") || line.hasPrefix("#import") {
            return true
        }
        if hasCLikePrefix(line) { return true }
        if line.hasPrefix("const "), line.contains("=") { return true }
        if (line.hasPrefix("let ") || line.hasPrefix("var ")) &&
            (line.contains("=") || line.contains(":")) { return true }
        if line.hasPrefix("return ") { return true }
        if line.hasPrefix("SELECT ") || line.hasPrefix("INSERT INTO ") ||
            line.hasPrefix("UPDATE ") || line.hasPrefix("DELETE FROM ") ||
            line.hasPrefix("CREATE TABLE ") {
            return true
        }
        if line.hasSuffix(";"), line.contains("(") || line.contains("=") || line.contains("[") {
            return true
        }
        if line.contains("=>"), line.contains("(") || line.contains("{") { return true }
        if line.contains("() {") || line.hasPrefix("</") || line.hasPrefix("<?") { return true }
        if line.hasPrefix("{"), line.hasSuffix("}"), line.contains(":") { return true }
        return looksLikeShellCommand(line)
    }

    private static func hasStrongCodePrefix(_ line: String) -> Bool {
        if strongPrefixes.contains(where: { line.hasPrefix($0) }) {
            if line.hasPrefix("public ") || line.hasPrefix("private ") ||
                line.hasPrefix("static ") || line.hasPrefix("async ") {
                return line.contains("(") || line.contains("=") || line.contains("{") || line.hasSuffix(":")
            }
            return true
        }
        return false
    }

    private static func hasCLikePrefix(_ line: String) -> Bool {
        for prefix in cLikePrefixes where line.hasPrefix(prefix) {
            let remainder = line.dropFirst(prefix.count)
            guard let first = remainder.first, first.isLetter || first == "_" else { continue }
            if line.contains("(") || line.hasSuffix("{") || line.hasSuffix(":") || line.contains(" {") {
                return true
            }
        }
        return false
    }

    private static func looksLikeShellCommand(_ line: String) -> Bool {
        let tokens = line.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard let command = tokens.first, shellCommands.contains(command), tokens.count >= 2 else {
            return false
        }
        let arguments = tokens.dropFirst()
        if arguments.contains(where: {
            $0.hasPrefix("-") || $0.hasPrefix("./") || $0.hasPrefix("/") ||
                $0.hasPrefix("~") || $0.hasPrefix(".") || $0.contains("/")
        }) {
            return true
        }
        switch command {
        case "git":
            return ["status", "log", "diff", "commit", "push", "pull", "fetch", "checkout",
                    "switch", "branch", "merge", "rebase", "clone", "add", "reset", "stash",
                    "remote", "init"].contains(tokens[1])
        case "brew":
            return ["install", "uninstall", "upgrade", "list", "search", "services", "update"].contains(tokens[1])
        case "npm", "pnpm", "yarn", "npx":
            return ["install", "run", "test", "build", "add", "remove", "dev", "start",
                    "create", "dlx", "exec", "init"].contains(tokens[1])
        case "docker":
            return ["run", "build", "ps", "images", "compose", "pull", "push", "exec"].contains(tokens[1])
        default:
            return false
        }
    }

    public static func fingerprint(for text: String) -> String {
        sha256(Data(("text:" + text).utf8))
    }

    public static func fingerprint(forImage data: Data) -> String {
        var payload = Data("image:".utf8)
        payload.append(data)
        return sha256(payload)
    }

    private static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
