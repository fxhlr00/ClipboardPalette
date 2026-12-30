import Foundation
import AppKit
import Combine

/// 剪切板历史的本地存储。所有界面调用都发生在主线程。
public final class ClipStore: ObservableObject {
    public let directoryURL: URL
    public let imagesDirectoryURL: URL
    public let historyURL: URL
    public let maxItemsPerKind: Int
    public let imageRetentionInterval: TimeInterval

    @Published public private(set) var items: [ClipItem] = []
    @Published public private(set) var lastError: String?

    private let fileManager = FileManager.default
    private let now: () -> Date

    // MARK: - 生命周期

    public init(directory: URL? = nil,
                maxItemsPerKind: Int = 5,
                imageRetentionInterval: TimeInterval = 72 * 3600,
                now: @escaping () -> Date = Date.init) {
        let root = directory ?? Self.defaultDirectory()
        self.directoryURL = root
        self.imagesDirectoryURL = root.appendingPathComponent("images", isDirectory: true)
        self.historyURL = root.appendingPathComponent("history.json")
        self.maxItemsPerKind = max(1, maxItemsPerKind)
        self.imageRetentionInterval = max(1, imageRetentionInterval)
        self.now = now

        do {
            try fileManager.createDirectory(at: imagesDirectoryURL, withIntermediateDirectories: true)
        } catch {
            lastError = "无法创建数据目录：\(error.localizedDescription)"
        }

        load()
        if enforceLimit() {
            save()
        }
    }

    public static func defaultDirectory() -> URL {
        if let override = ProcessInfo.processInfo.environment["CLIPBOARD_PALETTE_DATA_DIR"],
           !override.isEmpty {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent("ClipboardPalette", isDirectory: true)
    }

    // MARK: - 捕获

    /// 保存一条新内容；重复内容不新增条目，而是移到最近使用位置。
    @discardableResult
    public func capture(payload: ClipboardPayload) -> ClipItem? {
        let timestamp = now()

        if let existingIndex = items.firstIndex(where: { $0.fingerprint == payload.fingerprint && !$0.isQuickReply }) {
            var existing = items.remove(at: existingIndex)
            existing.lastUsedAt = timestamp
            if let source = payload.sourceApp?.trimmingCharacters(in: .whitespacesAndNewlines),
               !source.isEmpty {
                existing.sourceApp = source
            }
            items.insert(existing, at: 0)
            _ = enforceLimit()
            save()
            return existing
        }

        let id = UUID()
        var imageFileName: String?
        var pixelWidth: Int?
        var pixelHeight: Int?

        if payload.kind == .image {
            guard let imageData = payload.imageData, !imageData.isEmpty else { return nil }
            let fileName = "\(id.uuidString).png"
            let fileURL = imagesDirectoryURL.appendingPathComponent(fileName)
            do {
                try fileManager.createDirectory(at: imagesDirectoryURL, withIntermediateDirectories: true)
                try imageData.write(to: fileURL, options: .atomic)
            } catch {
                lastError = "无法保存图片：\(error.localizedDescription)"
                return nil
            }
            imageFileName = fileName
            if let rep = NSBitmapImageRep(data: imageData) {
                pixelWidth = rep.pixelsWide
                pixelHeight = rep.pixelsHigh
            }
        } else {
            guard let text = payload.text,
                  !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return nil
            }
        }

        let item = ClipItem(
            id: id,
            kind: payload.kind,
            text: payload.kind == .image ? nil : payload.text,
            imageFileName: imageFileName,
            fingerprint: payload.fingerprint,
            createdAt: timestamp,
            lastUsedAt: timestamp,
            sourceApp: payload.sourceApp,
            pixelWidth: pixelWidth,
            pixelHeight: pixelHeight
        )
        items.insert(item, at: 0)
        _ = enforceLimit()
        save()
        return item
    }

    // MARK: - 修改

    /// 添加一条快捷回复（文本/链接/代码或图片）。快捷回复不参与条数与 72 小时自动清理。
    @discardableResult
    public func addQuickReply(payload: ClipboardPayload) -> ClipItem? {
        let timestamp = now()
        if let existingIndex = items.firstIndex(where: { $0.isQuickReply && $0.fingerprint == payload.fingerprint }) {
            var existing = items.remove(at: existingIndex)
            existing.lastUsedAt = timestamp
            items.insert(existing, at: 0)
            save()
            return existing
        }

        let id = UUID()
        var imageFileName: String?
        var pixelWidth: Int?
        var pixelHeight: Int?

        if payload.kind == .image {
            guard let imageData = payload.imageData, !imageData.isEmpty else { return nil }
            let fileName = "\(id.uuidString).png"
            let fileURL = imagesDirectoryURL.appendingPathComponent(fileName)
            do {
                try fileManager.createDirectory(at: imagesDirectoryURL, withIntermediateDirectories: true)
                try imageData.write(to: fileURL, options: .atomic)
            } catch {
                lastError = "无法保存图片：\(error.localizedDescription)"
                return nil
            }
            imageFileName = fileName
            if let rep = NSBitmapImageRep(data: imageData) {
                pixelWidth = rep.pixelsWide
                pixelHeight = rep.pixelsHigh
            }
        } else {
            guard let text = payload.text,
                  !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        }

        let item = ClipItem(
            id: id,
            kind: payload.kind,
            text: payload.kind == .image ? nil : payload.text,
            imageFileName: imageFileName,
            fingerprint: payload.fingerprint,
            createdAt: timestamp,
            lastUsedAt: timestamp,
            sourceApp: payload.sourceApp,
            pixelWidth: pixelWidth,
            pixelHeight: pixelHeight,
            isQuickReply: true,
            quickParts: payload.kind == .image
                ? [QuickReplyPart(isImage: true, imageFileName: imageFileName)]
                : [QuickReplyPart(isImage: false, text: payload.text)]
        )
        items.insert(item, at: 0)
        save()
        return item
    }

    /// 用任意有序的文字/图片组合创建一条新的快捷回复（不自动删除、不限条数）。
    @discardableResult
    public func createQuickReply(parts drafts: [QuickReplyDraft], tag: String?) -> ClipItem? {
        guard let built = buildQuickParts(from: drafts) else { return nil }
        let timestamp = now()
        let combinedText = built.textSummary.isEmpty ? nil : built.textSummary
        let kind: ClipKind = built.hasText
            ? (built.parts.contains(where: { $0.isImage }) ? .text : ClipClassifier.classify(combinedText ?? ""))
            : .image
        let fingerprintSource = combinedText ?? built.parts.compactMap(\.imageFileName).joined(separator: "|")
        let item = ClipItem(
            kind: kind,
            text: combinedText,
            imageFileName: built.firstImageFileName,
            fingerprint: ClipClassifier.fingerprint(for: "\(UUID().uuidString):\(fingerprintSource)"),
            createdAt: timestamp,
            lastUsedAt: timestamp,
            sourceApp: nil,
            pixelWidth: built.pixelWidth,
            pixelHeight: built.pixelHeight,
            isQuickReply: true,
            customTag: cleanedTag(tag),
            quickParts: built.parts
        )
        items.insert(item, at: 0)
        save()
        return item
    }

    /// 更新快捷回复的内容片段与自定义标签。
    @discardableResult
    public func updateQuickReply(id: UUID, parts drafts: [QuickReplyDraft], tag: String?) -> Bool {
        guard let index = items.firstIndex(where: { $0.id == id }), items[index].isQuickReply,
              let built = buildQuickParts(from: drafts) else { return false }
        let combinedText = built.textSummary.isEmpty ? nil : built.textSummary
        let kind: ClipKind = built.hasText
            ? (built.parts.contains(where: { $0.isImage }) ? .text : ClipClassifier.classify(combinedText ?? ""))
            : .image
        items[index].kind = kind
        items[index].text = combinedText
        items[index].imageFileName = built.firstImageFileName
        items[index].pixelWidth = built.pixelWidth
        items[index].pixelHeight = built.pixelHeight
        items[index].quickParts = built.parts
        items[index].customTag = cleanedTag(tag)
        items[index].lastUsedAt = now()
        removeOrphanedImageFiles()
        save()
        return true
    }

    private func cleanedTag(_ tag: String?) -> String? {
        guard let trimmed = tag?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }

    private func buildQuickParts(from drafts: [QuickReplyDraft]) -> (
        parts: [QuickReplyPart],
        hasText: Bool,
        textSummary: String,
        firstImageFileName: String?,
        pixelWidth: Int?,
        pixelHeight: Int?
    )? {
        var parts: [QuickReplyPart] = []
        var textPieces: [String] = []
        var firstImageFileName: String?
        var firstPixelWidth: Int?
        var firstPixelHeight: Int?

        for draft in drafts {
            switch draft {
            case .text(let raw):
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { continue }
                parts.append(QuickReplyPart(isImage: false, text: trimmed))
                textPieces.append(trimmed)
            case .image(let data):
                guard !data.isEmpty else { continue }
                let fileName = "\(UUID().uuidString).png"
                let url = imagesDirectoryURL.appendingPathComponent(fileName)
                do {
                    try fileManager.createDirectory(at: imagesDirectoryURL, withIntermediateDirectories: true)
                    try data.write(to: url, options: .atomic)
                } catch {
                    lastError = "无法保存快捷回复图片：\(error.localizedDescription)"
                    return nil
                }
                parts.append(QuickReplyPart(isImage: true, imageFileName: fileName))
                if firstImageFileName == nil {
                    firstImageFileName = fileName
                    if let rep = NSBitmapImageRep(data: data) {
                        firstPixelWidth = rep.pixelsWide
                        firstPixelHeight = rep.pixelsHigh
                    }
                }
            }
        }
        let summary = textPieces.joined(separator: "\n")
        guard !parts.isEmpty, (!summary.isEmpty || firstImageFileName != nil) else { return nil }
        return (parts, !summary.isEmpty, summary, firstImageFileName, firstPixelWidth, firstPixelHeight)
    }

    /// 将某条记录加入或移出快捷回复（同一条目移动，不重复占用存储）。
    public func setQuickReply(id: UUID, _ enabled: Bool) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].isQuickReply = enabled
        items[index].lastUsedAt = now()
        _ = enforceLimit()
        save()
    }

    public func touch(id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].lastUsedAt = now()
        save()
    }

    public func delete(id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        let removed = items.remove(at: index)
        removeImageFiles(for: [removed])
        save()
    }

    public func clearAll() {
        guard !items.isEmpty else { return }
        let removed = items
        items.removeAll()
        removeImageFiles(for: removed)
        save()
    }

    public func imageURL(for item: ClipItem) -> URL? {
        guard let fileName = item.imageFileName,
              !fileName.isEmpty,
              (fileName as NSString).lastPathComponent == fileName else { return nil }
        return imagesDirectoryURL.appendingPathComponent(fileName)
    }

    public func imageURL(forFileName fileName: String) -> URL? {
        guard !fileName.isEmpty, (fileName as NSString).lastPathComponent == fileName else { return nil }
        return imagesDirectoryURL.appendingPathComponent(fileName)
    }

    // MARK: - 持久化

    private func load() {
        guard fileManager.fileExists(atPath: historyURL.path) else {
            items = []
            return
        }
        do {
            let data = try Data(contentsOf: historyURL)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            var decoded = try decoder.decode([ClipItem].self, from: data)
            decoded.removeAll { item in
                if item.kind == .image {
                    guard let fileName = item.imageFileName,
                          !fileName.isEmpty,
                          (fileName as NSString).lastPathComponent == fileName else {
                        return true
                    }
                    let url = imagesDirectoryURL.appendingPathComponent(fileName)
                    return !fileManager.fileExists(atPath: url.path)
                }
                return (item.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
            items = decoded
        } catch {
            let backupURL = directoryURL.appendingPathComponent("history.corrupt-\(Int(Date().timeIntervalSince1970)).json")
            try? fileManager.copyItem(at: historyURL, to: backupURL)
            items = []
            lastError = "历史文件损坏，已备份并重新开始。"
            NSLog("ClipboardPalette: failed to load history: \(error.localizedDescription)")
        }
    }

    private func save() {
        do {
            try fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(items)
            try data.write(to: historyURL, options: .atomic)
            lastError = nil
        } catch {
            lastError = "无法保存历史：\(error.localizedDescription)"
            NSLog("ClipboardPalette: failed to save history: \(error.localizedDescription)")
        }
    }

    @discardableResult
    private func enforceLimit() -> Bool {
        var removeIDs = Set<UUID>()
        // 文本、链接、代码按数量上限保留；图片不设条数上限。
        for kind in [ClipKind.text, .link, .code] {
            let oldest = items
                .filter { $0.kind == kind && !$0.isQuickReply }
                .sorted { lhs, rhs in
                    if lhs.lastUsedAt != rhs.lastUsedAt { return lhs.lastUsedAt < rhs.lastUsedAt }
                    return lhs.createdAt < rhs.createdAt
                }
            let overflow = oldest.count - maxItemsPerKind
            if overflow > 0 {
                removeIDs.formUnion(oldest.prefix(overflow).map(\.id))
            }
        }

        // 图片按 72 小时滚动保留：每张图片从最近复制起满 72 小时即清理。
        let referenceNow = now()
        let expiredImageIDs = items
            .filter { $0.kind == .image && !$0.isQuickReply && referenceNow.timeIntervalSince($0.lastUsedAt) >= imageRetentionInterval }
            .map(\.id)
        removeIDs.formUnion(expiredImageIDs)

        guard !removeIDs.isEmpty else {
            removeOrphanedImageFiles()
            return false
        }
        let removed = items.filter { removeIDs.contains($0.id) }
        items.removeAll { removeIDs.contains($0.id) }
        removeImageFiles(for: removed)
        removeOrphanedImageFiles()
        return true
    }

    /// 由定时器调用：清理超过保留天数的图片并保存结果，返回是否有变更。
    @discardableResult
    public func cleanupExpiredImages() -> Bool {
        let changed = enforceLimit()
        if changed { save() }
        return changed
    }

    /// 清理不再被任何记录引用的残留图片文件。
    private func removeOrphanedImageFiles() {
        let referenced = items.reduce(into: Set<String>()) { result, item in
            result.formUnion(item.referencedImageFileNames)
        }
        guard let files = try? fileManager.contentsOfDirectory(
            at: imagesDirectoryURL,
            includingPropertiesForKeys: nil
        ) else { return }
        for url in files where url.pathExtension == "png" && !referenced.contains(url.lastPathComponent) {
            try? fileManager.removeItem(at: url)
        }
    }

    private func removeImageFiles(for removedItems: [ClipItem]) {
        // 统一交给孤立文件清理，避免误删仍被其它快捷回复共享引用的图片文件。
        removeOrphanedImageFiles()
    }
}
