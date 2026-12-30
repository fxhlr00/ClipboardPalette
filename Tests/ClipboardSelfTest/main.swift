import Foundation
import AppKit
import Darwin
import ClipboardCore

// MARK: - 极简自测框架（Command Line Tools 即可运行）

var totalChecks = 0
var failureCount = 0
var temporaryDirectories: [URL] = []

func fail(_ message: String, file: StaticString = #fileID, line: UInt = #line) {
    failureCount += 1
    print("  ✗ \(message) [\(file):\(line)]")
}

func check(_ condition: @autoclosure () -> Bool, _ message: String = "条件应为真", file: StaticString = #fileID, line: UInt = #line) {
    totalChecks += 1
    if !condition() { fail(message, file: file, line: line) }
}

func checkEqual<T: Equatable>(_ actual: T, _ expected: T, _ message: String = "", file: StaticString = #fileID, line: UInt = #line) {
    totalChecks += 1
    if actual != expected {
        let prefix = message.isEmpty ? "" : "\(message) — "
        fail("\(prefix)实际 \(actual)，期望 \(expected)", file: file, line: line)
    }
}

func test(_ name: String, _ body: () throws -> Void) {
    let before = failureCount
    do {
        try body()
    } catch {
        fail("抛出未预期错误：\(error)")
    }
    if failureCount == before {
        print("  ✓ \(name)")
    } else {
        print("  ✗ \(name)")
    }
}

final class TestClock {
    var now = Date(timeIntervalSince1970: 1_700_000_000)
    func advance(_ seconds: TimeInterval) { now = now.addingTimeInterval(seconds) }
}

func makeTemporaryDirectory() -> URL {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("ClipboardPaletteTests-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    temporaryDirectories.append(directory)
    return directory
}

func makeStore(maxItemsPerKind: Int = 5) -> (ClipStore, TestClock, URL) {
    let directory = makeTemporaryDirectory()
    let clock = TestClock()
    let store = ClipStore(directory: directory, maxItemsPerKind: maxItemsPerKind, now: { clock.now })
    return (store, clock, directory)
}

func makePNG(width: Int = 2, height: Int = 2, color: NSColor = .systemIndigo) -> Data {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: width,
        pixelsHigh: height,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    let components = color.usingColorSpace(.deviceRGB) ?? color
    let r = UInt8(clamping: Int(round(components.redComponent * 255)))
    let g = UInt8(clamping: Int(round(components.greenComponent * 255)))
    let b = UInt8(clamping: Int(round(components.blueComponent * 255)))
    if let bitmap = rep.bitmapData {
        for i in 0..<(width * height) {
            bitmap[i * 4 + 0] = r
            bitmap[i * 4 + 1] = g
            bitmap[i * 4 + 2] = b
            bitmap[i * 4 + 3] = 255
        }
    }
    return rep.representation(using: .png, properties: [:])!
}

// MARK: - 测试

print("ClipboardPalette 核心自测")

test("自动分类：链接、文本、代码") {
    checkEqual(ClipClassifier.classify("https://example.com/path?q=1"), .link)
    checkEqual(ClipClassifier.classify("www.apple.com"), .link)
    checkEqual(ClipClassifier.classify("请访问 https://example.com 查看详情"), .text)
    checkEqual(ClipClassifier.classify("今天下午三点和设计团队评审。\n记得带上配色方案。"), .text)
    checkEqual(ClipClassifier.classify("拿铁少冰，燕麦奶，不要糖。"), .text)
    checkEqual(ClipClassifier.classify("let answer = 42"), .code)
    checkEqual(ClipClassifier.classify("const name = 'Ada';"), .code)
    checkEqual(ClipClassifier.classify("{\"name\": \"ClipboardPalette\", \"ok\": true}"), .code)
    checkEqual(ClipClassifier.classify("def greet(name):\n    return f\"hi {name}\""), .code)
    checkEqual(ClipClassifier.classify("struct Clip: Identifiable {\n    let id = UUID()\n    let title: String\n}"), .code)
    checkEqual(ClipClassifier.classify("git status --short && git log --oneline -5"), .code)
    checkEqual(ClipClassifier.classify("git is a version control system"), .text)
    checkEqual(ClipClassifier.classify("SELECT id, name FROM users WHERE active = 1"), .code)
    checkEqual(ClipClassifier.classify("<!DOCTYPE html>\n<html><body>Hi</body></html>"), .code)
}

test("指纹稳定且区分内容") {
    checkEqual(ClipClassifier.fingerprint(for: "hello"), ClipClassifier.fingerprint(for: "hello"))
    check(ClipClassifier.fingerprint(for: "hello") != ClipClassifier.fingerprint(for: "hello "))
    let image = makePNG()
    checkEqual(ClipClassifier.fingerprint(forImage: image), ClipClassifier.fingerprint(forImage: image))
    check(ClipClassifier.fingerprint(forImage: image) != ClipClassifier.fingerprint(forImage: makePNG(width: 3, height: 2)))
}

test("重复内容去重并移到最近使用") {
    let (store, clock, _) = makeStore()
    guard let first = store.capture(payload: .text("alpha", sourceApp: "Notes")) else {
        return fail("首次捕获失败")
    }
    clock.advance(10)
    check(store.capture(payload: .text("beta", sourceApp: "Safari")) != nil)
    clock.advance(10)

    let again = store.capture(payload: .text("alpha", sourceApp: "Mail"))
    checkEqual(store.items.count, 2)
    checkEqual(again?.id, first.id)
    checkEqual(store.items.first?.text, "alpha")
    checkEqual(store.items.first?.sourceApp, "Mail")
    checkEqual(store.items.first?.lastUsedAt, clock.now)
}

test("空白内容和空图片被忽略") {
    let (store, _, _) = makeStore()
    check(store.capture(payload: .text("   \n  ", sourceApp: nil)) == nil)
    check(store.capture(payload: ClipboardPayload(kind: .image, fingerprint: "empty-image", sourceApp: nil)) == nil)
    check(store.items.isEmpty)
}

test("超过上限时淘汰最旧记录") {
    let (store, clock, _) = makeStore(maxItemsPerKind: 2)
    for text in ["one", "two", "three"] {
        _ = store.capture(payload: .text(text, sourceApp: nil))
        clock.advance(10)
    }
    checkEqual(store.items.map(\.text), ["three", "two"])
}

test("默认每个类型只保留最近 5 条") {
    let (store, clock, _) = makeStore()
    for index in 0..<7 {
        _ = store.capture(payload: .text("item\(index)", sourceApp: nil))
        clock.advance(5)
    }
    checkEqual(store.maxItemsPerKind, 5)
    checkEqual(store.items.count, 5)
    let model = PaletteModel(store: store, monitor: ClipboardMonitor())
    checkEqual(model.filteredItems.map(\.text), ["item6", "item5", "item4", "item3", "item2"])
    model.query = "item0"
    check(model.filteredItems.isEmpty)
}

test("文本类型的筛选与搜索结果最多展示 5 条") {
    let (store, clock, _) = makeStore(maxItemsPerKind: 20)
    for index in 0..<7 {
        _ = store.capture(payload: .text("note\(index)", sourceApp: nil))
        clock.advance(5)
    }
    let model = PaletteModel(store: store, monitor: ClipboardMonitor())
    checkEqual(model.filteredItems.count, 5)
    checkEqual(model.filteredItems.map(\.text), ["note6", "note5", "note4", "note3", "note2"])
    model.query = "note"
    checkEqual(model.filteredItems.count, 5)
    model.query = "note0"
    checkEqual(model.filteredItems.map(\.text), ["note0"])
}

test("文本、链接、代码各保留并展示最近 5 条，图片不限制 5 条") {
    let (store, clock, _) = makeStore()
    for index in 0..<7 {
        _ = store.capture(payload: .text("text\(index)", sourceApp: nil))
        clock.advance(1)
        _ = store.capture(payload: .text("https://example.com/\(index)", sourceApp: nil))
        clock.advance(1)
        _ = store.capture(payload: .text("let value\(index) = \(index)\n// 第二行注释\nprint(value\(index))", sourceApp: nil))
        clock.advance(1)
        _ = store.capture(payload: .image(makePNG(width: 2 + index, height: 2), sourceApp: nil))
        clock.advance(1)
    }

    checkEqual(store.items.count, 5 + 5 + 5 + 7, "文本 5 条、链接 5 条、代码 5 条、图片全部 7 张")
    checkEqual(store.items.filter { $0.kind == .text }.count, 5)
    checkEqual(store.items.filter { $0.kind == .link }.count, 5)
    checkEqual(store.items.filter { $0.kind == .code }.count, 5, "代码保留最近 5 条")
    checkEqual(store.items.filter { $0.kind == .image }.count, 7)
    let imageFiles = ((try? FileManager.default.contentsOfDirectory(atPath: store.imagesDirectoryURL.path)) ?? [])
        .filter { $0.hasSuffix(".png") }
    checkEqual(imageFiles.count, 7, "图片文件数量不受 5 条上限限制")

    let model = PaletteModel(store: store, monitor: ClipboardMonitor())
    checkEqual(model.count(for: .text), 5)
    checkEqual(model.count(for: .link), 5)
    checkEqual(model.count(for: .code), 5)
    checkEqual(model.count(for: .image), 7)

    for filter in [ClipFilter.text, .link, .code] {
        model.filter = filter
        checkEqual(model.filteredItems.count, 5, "\(filter.title) 筛选应展示 5 条")
    }

    model.filter = .code
    checkEqual(model.filteredItems.first?.text, "let value6 = 6\n// 第二行注释\nprint(value6)", "代码存储保留完整多行内容（展开后可见）")

    model.filter = .image
    checkEqual(model.filteredItems.count, 7, "图片筛选应展示保留期内的全部 7 张图片")
    checkEqual(model.filteredItems.first?.kind, .image)

    model.filter = .text
    model.query = "text0"
    check(model.filteredItems.isEmpty, "超出 5 条的旧文本应被清理")
    model.filter = .link
    model.query = "https://example.com/0"
    check(model.filteredItems.isEmpty, "超出 5 条的旧链接应被清理")
    model.filter = .code
    model.query = "value0"
    check(model.filteredItems.isEmpty, "超出 5 条的旧代码应被清理")
}

test("图片按 72 小时滚动保留，满 72 小时自动清理") {
    let (_, clock, _) = makeStore()
    let store72 = ClipStore(
        directory: makeTemporaryDirectory(),
        maxItemsPerKind: 5,
        imageRetentionInterval: 72 * 3600,
        now: { clock.now }
    )

    let t0 = clock.now
    let first = store72.capture(payload: .image(makePNG(color: .systemRed), sourceApp: nil))!
    let firstURL = store72.imageURL(for: first)!

    clock.advance(24 * 3600) // 24 小时后放第二张
    let second = store72.capture(payload: .image(makePNG(color: .systemBlue), sourceApp: nil))!
    let secondURL = store72.imageURL(for: second)!

    clock.now = t0.addingTimeInterval(72 * 3600 - 60) // 第 71 小时 59 分：第一张仍在
    check(!store72.cleanupExpiredImages())
    checkEqual(store72.items.count, 2)
    check(FileManager.default.fileExists(atPath: firstURL.path))

    clock.now = t0.addingTimeInterval(72 * 3600) // 满 72 小时：第一张被清理，第二张才 48 小时仍在
    check(store72.cleanupExpiredImages())
    checkEqual(store72.items.count, 1)
    check(!store72.items.contains { $0.id == first.id })
    check(store72.items.contains { $0.id == second.id })
    check(!FileManager.default.fileExists(atPath: firstURL.path), "到期图片文件应一并删除")
    check(FileManager.default.fileExists(atPath: secondURL.path))

    clock.now = t0.addingTimeInterval(24 * 3600 + 72 * 3600) // 第二张也满 72 小时
    check(store72.cleanupExpiredImages())
    check(store72.items.isEmpty)
    check(!FileManager.default.fileExists(atPath: secondURL.path))
}

test("图片保留期内数量不受 5 条限制，重新复制旧图会刷新保留时间") {
    let (_, clock, _) = makeStore()
    let store = ClipStore(
        directory: makeTemporaryDirectory(),
        maxItemsPerKind: 5,
        imageRetentionInterval: 72 * 3600,
        now: { clock.now }
    )

    let start = clock.now
    let oldImage = store.capture(payload: .image(makePNG(color: .systemTeal), sourceApp: nil))!

    // 24 小时后重新复制同一张图：去重并刷新 lastUsedAt，重新计算 72 小时。
    clock.advance(24 * 3600)
    _ = store.capture(payload: .image(makePNG(color: .systemTeal), sourceApp: nil))
    checkEqual(store.items.count, 1)

    // 在保留期内放入 8 张互不相同的图片，验证不按 5 条限制。
    clock.advance(12 * 3600)
    for i in 0..<8 {
        clock.advance(10)
        _ = store.capture(payload: .image(makePNG(width: 10 + i, height: 5), sourceApp: nil))
    }
    checkEqual(store.items.filter { $0.kind == .image }.count, 9)

    // 距首次复制已满 72+ 小时，但那张旧图在 24 小时时被重新复制过（距今仅 60 小时），仍应保留。
    clock.now = start.addingTimeInterval(72 * 3600 + 2 * 3600)
    _ = store.cleanupExpiredImages()
    checkEqual(store.items.contains { $0.id == oldImage.id }, true, "重新复制过的图片按最新时间保留")
    checkEqual(store.items.filter { $0.kind == .image }.count, 9)
}

test("清空历史记录删除全部内容") {
    let (store, clock, _) = makeStore()
    _ = store.capture(payload: .text("first", sourceApp: nil))
    clock.advance(5)
    _ = store.capture(payload: .text("second", sourceApp: nil))
    store.clearAll()
    check(store.items.isEmpty)
}

test("删除条目并持久化") {
    let (store, clock, directory) = makeStore()
    guard let first = store.capture(payload: .text("first", sourceApp: nil)) else { return fail("捕获失败") }
    clock.advance(5)
    _ = store.capture(payload: .text("second", sourceApp: nil))
    store.delete(id: first.id)
    checkEqual(store.items.map(\.text), ["second"])
    let reloaded = ClipStore(directory: directory)
    checkEqual(reloaded.items.map(\.text), ["second"])
}

test("持久化往返保留内容与来源") {
    let (store, clock, directory) = makeStore()
    guard let textItem = store.capture(payload: .text("persist me", sourceApp: "Notes")) else { return fail("捕获失败") }
    clock.advance(5)
    _ = store.capture(payload: .text("https://example.com/hello", sourceApp: "Safari"))

    let reloaded = ClipStore(directory: directory)
    checkEqual(reloaded.items.count, 2)
    checkEqual(reloaded.items.first { $0.kind == .link }?.text, "https://example.com/hello")
    checkEqual(reloaded.items.first { $0.id == textItem.id }?.sourceApp, "Notes")
    check(reloaded.lastError == nil)
}

test("损坏的历史文件会被备份并自动恢复") {
    let directory = makeTemporaryDirectory()
    try? Data("not valid json".utf8).write(to: directory.appendingPathComponent("history.json"))
    let store = ClipStore(directory: directory)
    check(store.items.isEmpty)
    check(store.lastError != nil)
    let files = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
    check(files.contains { $0.hasPrefix("history.corrupt-") && $0.hasSuffix(".json") })
    _ = store.capture(payload: .text("after recovery", sourceApp: nil))
    let reloaded = ClipStore(directory: directory)
    checkEqual(reloaded.items.map(\.text), ["after recovery"])
    check(reloaded.lastError == nil)
}

test("图片捕获、去重、持久化与清理") {
    let (store, clock, directory) = makeStore()
    let firstData = makePNG()
    let secondData = makePNG(width: 3, height: 3, color: .systemOrange)
    guard let first = store.capture(payload: .image(firstData, sourceApp: "Preview")),
          let firstURL = store.imageURL(for: first) else { return fail("图片捕获失败") }
    checkEqual(first.kind, .image)
    checkEqual(first.pixelWidth, 2)
    checkEqual(first.pixelHeight, 2)
    check(FileManager.default.fileExists(atPath: firstURL.path))
    checkEqual(try? Data(contentsOf: firstURL), firstData)

    _ = store.capture(payload: .image(firstData, sourceApp: "Preview"))
    checkEqual(store.items.count, 1)

    guard let second = store.capture(payload: .image(secondData, sourceApp: "Preview")),
          let secondURL = store.imageURL(for: second) else { return fail("第二张图片捕获失败") }
    checkEqual(store.items.count, 2)
    check(firstURL != secondURL)

    let reloaded = ClipStore(directory: directory, now: { clock.now })
    checkEqual(reloaded.items.count, 2)
    check(FileManager.default.fileExists(atPath: secondURL.path))
    reloaded.clearAll()
    check(reloaded.items.isEmpty)
    check(!FileManager.default.fileExists(atPath: firstURL.path))
    check(!FileManager.default.fileExists(atPath: secondURL.path))
}

test("图片不随数量上限淘汰，孤儿图片文件会被清理") {
    let (store, clock, _) = makeStore(maxItemsPerKind: 1)
    _ = store.capture(payload: .image(makePNG(color: .systemRed), sourceApp: nil))
    clock.advance(5)
    _ = store.capture(payload: .image(makePNG(width: 3, height: 2, color: .systemGreen), sourceApp: nil))
    checkEqual(store.items.filter { $0.kind == .image }.count, 2)

    // 文本仍按 maxItemsPerKind 限制。
    _ = store.capture(payload: .text("t1", sourceApp: nil))
    clock.advance(5)
    _ = store.capture(payload: .text("t2", sourceApp: nil))
    checkEqual(store.items.filter { $0.kind == .text }.count, 1)

    // 手动制造一个不在记录中的残留 PNG 文件，清理时应被移除。
    let orphan = store.imagesDirectoryURL.appendingPathComponent("orphan.png")
    try? Data("png".utf8).write(to: orphan)
    _ = store.cleanupExpiredImages()
    check(!FileManager.default.fileExists(atPath: orphan.path))
}

test("排序、搜索与筛选") {
    let (store, clock, _) = makeStore()
    _ = store.capture(payload: .text("Coffee with oat milk", sourceApp: "Notes"))
    clock.advance(5)
    _ = store.capture(payload: .text("https://example.com/code", sourceApp: "Safari"))
    clock.advance(5)
    _ = store.capture(payload: .text("今天下午开会", sourceApp: "Calendar"))

    let model = PaletteModel(store: store, monitor: ClipboardMonitor())
    checkEqual(model.filter, .text)
    checkEqual(model.filteredItems.map(\.text), ["今天下午开会", "Coffee with oat milk"])
    model.query = "coffee oat"
    checkEqual(model.filteredItems.map(\.text), ["Coffee with oat milk"])
    model.query = "coffee tea"
    check(model.filteredItems.isEmpty)

    model.query = ""
    model.filter = .link
    checkEqual(model.filteredItems.count, 1)
    checkEqual(model.filteredItems.first?.kind, .link)
    checkEqual(model.count(for: .text), 2)
    checkEqual(model.count(for: .link), 1)
    checkEqual(model.count(for: .code), 0)
    checkEqual(model.count(for: .image), 0)
    model.filter = .code
    check(model.filteredItems.isEmpty)
}

test("键盘选择与清除筛选") {
    let (store, clock, _) = makeStore()
    _ = store.capture(payload: .text("one", sourceApp: nil))
    clock.advance(5)
    guard let two = store.capture(payload: .text("two", sourceApp: nil)) else { return fail("捕获失败") }
    clock.advance(5)
    _ = store.capture(payload: .text("three", sourceApp: nil))

    let model = PaletteModel(store: store, monitor: ClipboardMonitor())
    checkEqual(model.selectedItem?.text, "three")
    model.moveSelection(by: 1)
    checkEqual(model.selectedItem?.id, two.id)
    model.moveSelection(by: -10)
    checkEqual(model.selectedIndex, 0)
    model.moveSelection(by: 10)
    checkEqual(model.selectedIndex, 2)

    model.query = "zzz"
    checkEqual(model.selectedIndex, 0)
    check(model.selectedItem == nil)
    model.clearFilters()
    checkEqual(model.query, "")
    checkEqual(model.filter, .text)
    check(model.selectedItem != nil)
}

test("删除与清空后的选择状态") {
    let (store, clock, _) = makeStore()
    guard let one = store.capture(payload: .text("one", sourceApp: nil)) else { return fail("捕获失败") }
    clock.advance(5)
    _ = store.capture(payload: .text("two", sourceApp: nil))
    clock.advance(5)
    _ = store.capture(payload: .text("three", sourceApp: nil))
    let model = PaletteModel(store: store, monitor: ClipboardMonitor())
    model.select(id: one.id)
    model.deleteSelected()
    checkEqual(model.items.count, 2)
    check(model.items.first { $0.id == one.id } == nil)
    check(model.selectedItem != nil)
    model.clearAll()
    check(model.items.isEmpty)
    checkEqual(model.selectedIndex, 0)
    check(model.selectedItem == nil)
}

test("复制文本和图片到剪切板并更新最近使用") {
    let (store, clock, _) = makeStore()
    let pasteboard = NSPasteboard(name: NSPasteboard.Name("ClipboardPaletteTests-\(UUID().uuidString)"))
    let monitor = ClipboardMonitor(pasteboard: pasteboard)
    let model = PaletteModel(store: store, monitor: monitor)

    guard let textItem = store.capture(payload: .text("hello clipboard", sourceApp: nil)) else { return fail("文本捕获失败") }
    clock.advance(5)
    let imageData = makePNG(width: 3, height: 2, color: .systemBlue)
    guard let imageItem = store.capture(payload: .image(imageData, sourceApp: nil)) else { return fail("图片捕获失败") }

    clock.advance(5)
    check(model.copy(textItem, closeAfter: false))
    checkEqual(pasteboard.string(forType: .string), "hello clipboard")
    checkEqual(model.filteredItems.first?.id, textItem.id)
    checkEqual(model.filteredItems.first?.lastUsedAt, clock.now)

    clock.advance(5)
    model.filter = .image
    check(model.copy(imageItem, closeAfter: false))
    checkEqual(pasteboard.data(forType: .png), imageData)
    check(pasteboard.data(forType: .tiff) != nil)
    checkEqual(model.filteredItems.first?.id, imageItem.id)
}

test("复制成功后的关闭回调只在需要时触发") {
    let (store, _, _) = makeStore()
    let pasteboard = NSPasteboard(name: NSPasteboard.Name("ClipboardPaletteTests-\(UUID().uuidString)"))
    let model = PaletteModel(store: store, monitor: ClipboardMonitor(pasteboard: pasteboard))
    guard let item = store.capture(payload: .text("close test", sourceApp: nil)) else { return fail("捕获失败") }
    var requests: [Bool] = []
    model.onRequestClose = { requests.append($0) }
    check(model.copy(item, closeAfter: false))
    check(requests.isEmpty)
    check(model.copy(item))
    checkEqual(requests, [true])
}

test("复制成功触发提示回调并携带复制的条目") {
    let (store, _, _) = makeStore()
    let pasteboard = NSPasteboard(name: NSPasteboard.Name("ClipboardToastTests-\(UUID().uuidString)"))
    let model = PaletteModel(store: store, monitor: ClipboardMonitor(pasteboard: pasteboard))
    let text = store.capture(payload: .text("toast content", sourceApp: nil))!
    var copiedItems: [UUID] = []
    model.onCopySuccess = { copiedItems.append($0.id) }

    check(model.copy(text))
    checkEqual(copiedItems, [text.id])
    // 不存在的条目不应触发提示
    let fake = ClipItem(kind: .text, text: "ghost")
    check(!model.copy(fake))
    checkEqual(copiedItems, [text.id])
}

test("暂停记录开关同步到监听器与状态回调") {
    let (store, _, _) = makeStore()
    let pasteboard = NSPasteboard(name: NSPasteboard.Name("ClipboardPaletteTests-\(UUID().uuidString)"))
    let monitor = ClipboardMonitor(pasteboard: pasteboard)
    let model = PaletteModel(store: store, monitor: monitor)
    var changes: [Bool] = []
    model.onPauseChanged = { changes.append($0) }
    check(!model.isPaused)
    check(!monitor.isPaused)
    model.togglePause()
    check(model.isPaused)
    check(monitor.isPaused)
    checkEqual(changes, [true])
    model.togglePause()
    check(!model.isPaused)
    check(!monitor.isPaused)
    checkEqual(changes, [true, false])
}

test("搜索词规范化与拆分") {
    checkEqual(ClipSearch.terms(from: "  Coffee   ＯＡＴ "), ["coffee", "oat"])
    check(ClipSearch.normalize("Café").contains("cafe"))
}

test("按序号复制对应条目（序号从 1 开始，越界不触发）") {
    let (store, clock, _) = makeStore()
    let pasteboard = NSPasteboard(name: NSPasteboard.Name("ClipboardPaletteIndexTests-\(UUID().uuidString)"))
    let model = PaletteModel(store: store, monitor: ClipboardMonitor(pasteboard: pasteboard))
    _ = store.capture(payload: .text("第一条", sourceApp: nil))
    clock.advance(5)
    _ = store.capture(payload: .text("第二条", sourceApp: nil))
    clock.advance(5)
    _ = store.capture(payload: .text("第三条", sourceApp: nil))
    model.filter = .text

    checkEqual(model.filteredItems.map(\.text), ["第三条", "第二条", "第一条"])
    var closeRequested = 0
    model.onRequestClose = { _ in closeRequested += 1 }

    check(!model.copy(atIndex: 0))
    check(!model.copy(atIndex: 4))
    check(!model.copy(atIndex: -1))
    checkEqual(closeRequested, 0)
    checkEqual(pasteboard.string(forType: .string), nil)

    check(model.copy(atIndex: 2))
    checkEqual(pasteboard.string(forType: .string), "第二条")
    checkEqual(closeRequested, 1)
}

test("分类顺序为快捷回复、文本、图片、链接、代码，且快捷键映射正确") {
    checkEqual(ClipFilter.allCases.map(\.title), ["快捷回复", "文本", "图片", "链接", "代码"])
    checkEqual(ClipFilter.allCases.map(\.shortcutKey), [nil, "1", "2", "3", "4"])
    checkEqual(ClipFilter(shortcutKey: "1"), .text)
    checkEqual(ClipFilter(shortcutKey: "2"), .image)
    checkEqual(ClipFilter(shortcutKey: "3"), .link)
    checkEqual(ClipFilter(shortcutKey: "4"), .code)
    check(ClipFilter(shortcutKey: "5") == nil)
    check(ClipFilter.quickReply.shortcutKey == nil)
}

test("快捷回复不限条数、永不自动清理，且与普通历史隔离") {
    let (store, clock, _) = makeStore()
    let pasteboard = NSPasteboard(name: NSPasteboard.Name("ClipboardQuickReplyTests-\(UUID().uuidString)"))
    let model = PaletteModel(store: store, monitor: ClipboardMonitor(pasteboard: pasteboard))

    var expectedIDs = Set<UUID>()
    for i in 1...20 {
        let item = store.addQuickReply(payload: .text("快捷回复-\(i)", sourceApp: nil))
        check(item != nil)
        if let id = item?.id { expectedIDs.insert(id) }
        clock.advance(10)
    }
    let imgData = makePNG(width: 4, height: 4)
    if let imgItem = store.addQuickReply(payload: ClipboardPayload.image(imgData, sourceApp: nil)) {
        expectedIDs.insert(imgItem.id)
    }
    checkEqual(expectedIDs.count, 21)

    // 超过 72 小时图片保留期且超过 10 天，普通历史新增 8 条后，快捷回复依然一条不少
    clock.advance(10 * 24 * 3600)
    for i in 1...8 {
        _ = store.capture(payload: .text("普通历史-\(i)", sourceApp: nil))
        clock.advance(10)
    }
    _ = store.cleanupExpiredImages()

    model.filter = .quickReply
    checkEqual(model.filteredItems.count, 21, "快捷回复展示不受每类 5 条限制")
    check(Set(model.filteredItems.map(\.id)).isSubset(of: expectedIDs))
    checkEqual(model.count(for: .quickReply), 21)

    model.filter = .text
    checkEqual(model.filteredItems.count, 5, "普通文本仍只保留最近 5 条")
    check(model.filteredItems.allSatisfy { !$0.isQuickReply })

    // 手动移出快捷回复
    let firstQuick = store.items.first(where: { $0.isQuickReply && $0.text == "快捷回复-1" })!
    store.setQuickReply(id: firstQuick.id, false)
    checkEqual(store.items.filter(\.isQuickReply).count, 20)

    // 手动复制与快捷回复相同的内容时，不会顶掉快捷回复本身
    _ = store.capture(payload: .text("快捷回复-20", sourceApp: nil))
    check(store.items.contains(where: { $0.isQuickReply && $0.text == "快捷回复-20" }))
}

test("快捷回复开关切换分类归属，旧版 JSON 无 isQuickReply 字段默认 false") {
    let (store, _, _) = makeStore()
    let text = store.capture(payload: .text("普通条目转快捷回复", sourceApp: nil))!
    check(ClipFilter.quickReply.matches(text) == false)
    store.setQuickReply(id: text.id, true)
    guard let updated = store.items.first(where: { $0.id == text.id }) else { return }
    check(updated.isQuickReply)
    check(ClipFilter.quickReply.matches(updated))
    check(ClipFilter.text.matches(updated) == false, "已加入快捷回复的条目不重复出现在文本标签")

    // 旧版 JSON 缺少 isQuickReply 也能正常解码
    let json: [String: Any] = [
        "id": UUID().uuidString,
        "kind": "text",
        "text": "old",
        "fingerprint": "fp",
        "createdAt": "2025-01-01T00:00:00Z",
        "lastUsedAt": "2025-01-01T00:00:00Z"
    ]
    let data = try! JSONSerialization.data(withJSONObject: json)
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let decoded = try! decoder.decode(ClipItem.self, from: data)
    check(!decoded.isQuickReply)
}

test("从当前剪贴板直接添加到快捷回复并切换标签") {
    let (store, _, _) = makeStore()
    let pasteboard = NSPasteboard(name: NSPasteboard.Name("ClipboardQuickReplyClipboard-\(UUID().uuidString)"))
    let monitor = ClipboardMonitor(pasteboard: pasteboard)
    let model = PaletteModel(store: store, monitor: monitor)
    monitor.write(text: "尊敬的顾客您好，感谢您的咨询！")
    check(model.addClipboardToQuickReplies())
    checkEqual(model.filter, .quickReply)
    checkEqual(model.filteredItems.count, 1)
    checkEqual(model.filteredItems.first?.text, "尊敬的顾客您好，感谢您的咨询！")
    check(model.filteredItems.first?.isQuickReply == true)
}

test("快捷回复支持创建、编辑、删除与自定义标签搜索") {
    let (store, _, _) = makeStore()
    let pasteboard = NSPasteboard(name: NSPasteboard.Name("ClipboardQuickEditTests-\(UUID().uuidString)"))
    let model = PaletteModel(store: store, monitor: ClipboardMonitor(pasteboard: pasteboard))

    check(model.createQuickReply(parts: [.text("您好！这里是售后支持。")], tag: "  客服问候  "))
    checkEqual(model.filter, .quickReply)
    checkEqual(model.filteredItems.count, 1)
    guard let item = model.filteredItems.first else { return }
    checkEqual(item.customTagOrNil, "客服问候")

    // 按自定义标签搜索也能命中
    model.query = "客服问候"
    checkEqual(model.filteredItems.count, 1)
    model.query = ""

    check(model.updateQuickReply(id: item.id, parts: [.text("新的售后回复内容")], tag: "售后政策"))
    checkEqual(model.filteredItems.count, 1)
    checkEqual(model.filteredItems.first?.customTagOrNil, "售后政策")
    checkEqual(model.filteredItems.first?.text, "新的售后回复内容")
    model.query = "售后政策"
    checkEqual(model.filteredItems.count, 1)
    model.query = "客服问候"
    checkEqual(model.filteredItems.count, 0)
    model.query = ""

    // 空白标签归一化为 nil
    check(model.updateQuickReply(id: item.id, parts: [.text("新的售后回复内容")], tag: "   "))
    check(model.filteredItems.first?.customTagOrNil == nil)

    // 空内容不能覆盖已有快捷回复
    check(!model.updateQuickReply(id: item.id, parts: [.text("   ")], tag: "x"))
    checkEqual(model.filteredItems.count, 1)

    // 手动删除
    model.delete(id: item.id)
    checkEqual(store.items.filter(\.isQuickReply).count, 0)
}

test("混合快捷回复（文本+链接+多图）多格式写回剪贴板且图片文件安全清理") {
    let (store, clock, _) = makeStore()
    let pasteboard = NSPasteboard(name: NSPasteboard.Name("ClipboardQuickMixTests-\(UUID().uuidString)"))
    let monitor = ClipboardMonitor(pasteboard: pasteboard)
    let model = PaletteModel(store: store, monitor: monitor)

    let png1 = makePNG(width: 20, height: 10, color: .systemBlue)
    let png2 = makePNG(width: 30, height: 15, color: .systemRed)
    check(model.createQuickReply(parts: [
        .text("第一张图："),
        .image(png1),
        .text("链接：https://example.com/page"),
        .image(png2)
    ], tag: "图文教程"))

    guard let item = model.filteredItems.first else { return }
    checkEqual(item.kind, .text, "图文混合快捷回复以图文卡片展示")
    checkEqual(item.resolvedQuickParts.count, 4)
    let referenced = Array(item.referencedImageFileNames)
    checkEqual(referenced.count, 2, "两张不同图片都落盘引用")
    for name in referenced {
        check(FileManager.default.fileExists(atPath: store.imageURL(forFileName: name)!.path))
    }

    // 超过 72 小时甚至 100 天也不会被自动清理
    clock.advance(100 * 24 * 3600)
    _ = store.cleanupExpiredImages()
    for name in referenced {
        check(FileManager.default.fileExists(atPath: store.imageURL(forFileName: name)!.path), "快捷回复图片永不自动过期删除")
    }

    // 复制写回：正常直接写入纯文本与富文本（非懒加载）
    check(model.copy(item, closeAfter: false))
    checkEqual(pasteboard.string(forType: .string), "第一张图：\n链接：https://example.com/page")
    let plainHtml = pasteboard.data(forType: .html).flatMap { String(data: $0, encoding: .utf8) } ?? ""
    check(plainHtml.contains("data:image/png;base64,"))

    // 编辑后移除一张图片：未再被引用的旧文件清理，仍引用的图片保留
    check(model.updateQuickReply(id: item.id, parts: [.text("只剩文字说明")], tag: "纯文字回复"))
    checkEqual(store.items.first(where: { $0.id == item.id })?.kind, .text)
    for name in referenced {
        check(!FileManager.default.fileExists(atPath: store.imageURL(forFileName: name)!.path), "编辑后旧图片文件应被清理")
    }
}

test("链接地址规范化") {
    checkEqual(ClipClassifier.webURL(from: "www.apple.com")?.absoluteString, "https://www.apple.com")
    checkEqual(ClipClassifier.webURL(from: " https://example.com/a?b=1 ")?.absoluteString, "https://example.com/a?b=1")
    check(ClipClassifier.webURL(from: "ftp://example.com") == nil)
    check(ClipClassifier.webURL(from: "hello world") == nil)
    check(ClipClassifier.webURL(from: "https://example.com/a b") == nil)
    check(ClipClassifier.webURL(from: "") == nil)
}

test("代码保存格式识别") {
    checkEqual(CodeFileFormat.detect(from: "{\"name\": \"ClipboardPalette\", \"ok\": true}"), .json)
    checkEqual(CodeFileFormat.detect(from: "import SwiftUI\nstruct View: View { var body: some View { Text(\"Hi\") } }"), .swift)
    checkEqual(CodeFileFormat.detect(from: "struct Clip: Identifiable {\n    let id = UUID()\n}"), .swift)
    checkEqual(CodeFileFormat.detect(from: "def greet(name):\n    return f\"hi {name}\""), .python)
    checkEqual(CodeFileFormat.detect(from: "const answer = 42;\nconsole.log(answer);"), .javascript)
    checkEqual(CodeFileFormat.detect(from: "interface User {\n  name: string\n}"), .typescript)
    checkEqual(CodeFileFormat.detect(from: "<!DOCTYPE html>\n<html><body>Hi</body></html>"), .html)
    checkEqual(CodeFileFormat.detect(from: "body { color: red; margin: 0; }"), .css)
    checkEqual(CodeFileFormat.detect(from: "#!/bin/bash\necho hello"), .shell)
    checkEqual(CodeFileFormat.detect(from: "SELECT id, name FROM users"), .sql)
    checkEqual(CodeFileFormat.detect(from: "# 标题\n\n```swift\nlet x = 1\n```"), .markdown)
    checkEqual(CodeFileFormat.detect(from: "just some plain notes"), .plainText)
    checkEqual(CodeFileFormat.detect(from: ""), .plainText)

    let extensions = CodeFileFormat.allCases.map(\.ext)
    checkEqual(Set(extensions).count, extensions.count, "各保存格式的扩展名不应重复")
    checkEqual(CodeFileFormat.swift.defaultFileName, "snippet.swift")
    check(CodeFileFormat.allCases.allSatisfy { !$0.menuTitle.isEmpty && $0.menuTitle.contains(".\($0.ext)") })
}

test("重新呈现时重置搜索、筛选与选择并推进令牌") {
    let (store, _, _) = makeStore()
    _ = store.capture(payload: .text("first item", sourceApp: nil))
    _ = store.capture(payload: .text("second item", sourceApp: nil))
    let model = PaletteModel(store: store, monitor: ClipboardMonitor())
    model.query = "second"
    model.filter = .link
    model.moveSelection(by: 1)
    let tokenBefore = model.presentationToken
    model.prepareForPresentation()
    checkEqual(model.query, "")
    checkEqual(model.filter, .text)
    checkEqual(model.selectedIndex, 0)
    checkEqual(model.presentationToken, tokenBefore + 1)
}

test("重新呈现时默认选中最近一条记录的类型") {
    let (store, clock, _) = makeStore()
    _ = store.capture(payload: .text("hello", sourceApp: nil))
    clock.advance(5)
    _ = store.capture(payload: .image(makePNG(), sourceApp: nil))
    let model = PaletteModel(store: store, monitor: ClipboardMonitor())
    checkEqual(model.filter, .text)
    model.prepareForPresentation()
    checkEqual(model.filter, .image)
    checkEqual(model.filteredItems.count, 1)
}

// MARK: - 定位与双 Command 键

test("固定尺寸弹窗对齐活动窗口右上角") {
    let size = CGSize(width: 420, height: 560)
    let screen = CGRect(x: 0, y: 0, width: 1600, height: 1000)
    let anchor = CGRect(x: 100, y: 200, width: 800, height: 700)
    let frame = PanelPlacement.frame(anchorWindow: anchor, screenVisibleFrame: screen, panelSize: size)
    checkEqual(frame.size, size)
    checkEqual(frame.origin.x, anchor.maxX - size.width - 12)
    checkEqual(frame.origin.y, anchor.maxY - size.height - 12)
    checkEqual(frame, CGRect(x: 468, y: 328, width: 420, height: 560))
}

test("弹窗超出屏幕时保持尺寸并平移回可见区域") {
    let size = CGSize(width: 420, height: 560)
    let screen = CGRect(x: 0, y: 0, width: 1600, height: 1000)
    let anchor = CGRect(x: 1500, y: 10, width: 200, height: 100)
    let frame = PanelPlacement.frame(anchorWindow: anchor, screenVisibleFrame: screen, panelSize: size, inset: 12, screenMargin: 8)
    checkEqual(frame.size, size)
    checkEqual(frame.origin.x, 1600 - 8 - 420)
    checkEqual(frame.origin.y, 8)
}

test("没有活动窗口时回退到屏幕右上角") {
    let size = CGSize(width: 420, height: 560)
    let screen = CGRect(x: 0, y: 0, width: 1600, height: 1000)
    let frame = PanelPlacement.frame(anchorWindow: nil, screenVisibleFrame: screen, panelSize: size, inset: 12, screenMargin: 8)
    checkEqual(frame.size, size)
    checkEqual(frame.origin, CGPoint(x: 1600 - 420 - 12, y: 1000 - 560 - 12))
}

test("Quartz 顶左坐标转换为 AppKit 底左坐标") {
    let converted = PanelPlacement.screenRect(
        fromCGWindowBounds: CGRect(x: 8, y: 38, width: 641, height: 978),
        primaryScreenHeight: 1024
    )
    checkEqual(converted, CGRect(x: 8, y: 8, width: 641, height: 978))
}

test("按最大交集选择锚定窗口所在屏幕") {
    let left = CGRect(x: 0, y: 0, width: 1000, height: 900)
    let right = CGRect(x: 1000, y: 0, width: 1000, height: 900)
    checkEqual(PanelPlacement.bestScreenIndex(anchorWindow: CGRect(x: 800, y: 100, width: 500, height: 500), screenFrames: [left, right]), 1)
    checkEqual(PanelPlacement.bestScreenIndex(anchorWindow: CGRect(x: 50, y: 100, width: 400, height: 500), screenFrames: [left, right]), 0)
    checkEqual(PanelPlacement.bestScreenIndex(anchorWindow: nil, screenFrames: [left, right], mouseLocation: CGPoint(x: 1200, y: 100)), 1)
    check(PanelPlacement.bestScreenIndex(anchorWindow: nil, screenFrames: [left, right], mouseLocation: nil) == nil)
}

test("双击单个 Command 键状态机：间隔内两次干净松开会触发，超时或三连击不误触") {
    var tap = CommandDoubleTapState(maxInterval: 0.35)
    let t0 = Date(timeIntervalSince1970: 1000)
    check(!tap.registerCleanRelease(at: t0), "第一次松开不触发")
    check(tap.registerCleanRelease(at: t0.addingTimeInterval(0.2)), "0.2 秒内第二次松开会触发")
    check(!tap.registerCleanRelease(at: t0.addingTimeInterval(0.25)), "触发后重置，第三次连续按下不直接连发")
    check(tap.registerCleanRelease(at: t0.addingTimeInterval(0.45)), "新一轮第二次松开会触发")

    var slow = CommandDoubleTapState(maxInterval: 0.35)
    check(!slow.registerCleanRelease(at: t0))
    check(!slow.registerCleanRelease(at: t0.addingTimeInterval(0.6)), "间隔超过 0.35 秒不触发双击")
    slow.reset()
    check(!slow.registerCleanRelease(at: t0.addingTimeInterval(0.65)), "重置后计数重新开始")
}

test("混排快捷回复复制触发分段回调，普通复制清除分段标记") {
    let (store, _, _) = makeStore()
    let pasteboard = NSPasteboard(name: NSPasteboard.Name("ClipboardSegmentCbTests-\(UUID().uuidString)"))
    let monitor = ClipboardMonitor(pasteboard: pasteboard)
    let model = PaletteModel(store: store, monitor: monitor)
    let png = makePNG(width: 6, height: 6)
    _ = model.createQuickReply(parts: [.text("第一段"), .image(png), .text("第二段")], tag: nil)
    _ = store.capture(payload: .text("普通文本", sourceApp: nil))
    model.filter = .quickReply
    var callbacks: [[QuickReplyDraft]?] = []
    model.onMixedQuickReplyCopy = { callbacks.append($0) }
    guard let quick = model.filteredItems.first else { return }
    check(model.copy(quick, closeAfter: false))
    checkEqual(callbacks.count, 1)
    checkEqual(callbacks.first.flatMap { $0 }?.count ?? 0, 3)
    model.filter = .text
    check(model.copy(atIndex: 1))
    checkEqual(callbacks.count, 2)
    check(callbacks.last.map { $0 == nil } ?? false)
}

// MARK: - 收尾

for directory in temporaryDirectories {
    try? FileManager.default.removeItem(at: directory)
}

print("")
if failureCount == 0 {
    print("全部通过：\(totalChecks) 项检查。")
    exit(0)
} else {
    print("失败：\(failureCount) 项；共 \(totalChecks) 项检查。")
    exit(1)
}


