import AppKit
import CoreGraphics

let arguments = CommandLine.arguments
let outputPath = arguments.count > 1 ? arguments[1] : "AppIcon-1024.png"
let pixelSize = 1024

guard let bitmap = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: pixelSize,
    pixelsHigh: pixelSize,
    bitsPerSample: 8,
    samplesPerPixel: 4,
    hasAlpha: true,
    isPlanar: false,
    colorSpaceName: .deviceRGB,
    bytesPerRow: 0,
    bitsPerPixel: 0
), let graphics = NSGraphicsContext(bitmapImageRep: bitmap) else {
    fatalError("无法创建位图上下文")
}

let colorSpace = CGColorSpaceCreateDeviceRGB()
func rgba(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: colorSpace, components: [r, g, b, a])!
}
func rounded(_ rect: CGRect, _ radius: CGFloat) -> CGPath {
    CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
}
func fillRounded(_ rect: CGRect, _ radius: CGFloat, _ color: CGColor, in ctx: CGContext) {
    ctx.addPath(rounded(rect, radius))
    ctx.setFillColor(color)
    ctx.fillPath()
}

NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = graphics
guard let ctx = NSGraphicsContext.current?.cgContext else { fatalError("无法获取上下文") }
ctx.setAllowsAntialiasing(true)
ctx.setShouldAntialias(true)

// 纯扁平品牌主题蓝 #0098FF 背景圆角方块（无渐变、无阴影）
let accentBlue = rgba(0, 152.0 / 255.0, 1.0, 1.0)
let white = rgba(1, 1, 1, 1)
fillRounded(CGRect(x: 64, y: 64, width: 896, height: 896), 206, accentBlue, in: ctx)

// 白色剪贴板外框（居中 x:246..778）
fillRounded(CGRect(x: 246, y: 156, width: 532, height: 648), 74, white, in: ctx)

// 内部蓝色内页区域
fillRounded(CGRect(x: 298, y: 212, width: 428, height: 456), 40, accentBlue, in: ctx)

// 三条白色内容横线（在内页中对称垂直居中）
fillRounded(CGRect(x: 346, y: 497, width: 332, height: 38), 19, white, in: ctx)
fillRounded(CGRect(x: 346, y: 421, width: 332, height: 38), 19, white, in: ctx)
fillRounded(CGRect(x: 346, y: 345, width: 210, height: 38), 19, white, in: ctx)

// 顶部白色夹扣与蓝色夹孔
fillRounded(CGRect(x: 348, y: 748, width: 328, height: 108), 50, white, in: ctx)
fillRounded(CGRect(x: 432, y: 785, width: 160, height: 34), 17, accentBlue, in: ctx)

NSGraphicsContext.restoreGraphicsState()
guard let png = bitmap.representation(using: .png, properties: [:]) else { fatalError("无法导出 PNG") }
try png.write(to: URL(fileURLWithPath: outputPath))
print("已生成扁平主题蓝图标 \(outputPath)")
