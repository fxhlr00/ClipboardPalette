import Foundation
import CoreGraphics

/// 纯几何计算，便于测试固定尺寸弹窗的右上角定位。
public enum PanelPlacement {
    /// 弹窗右上角对齐锚定窗口的右上角，并向窗口内部缩进 `inset`。
    /// 如果超出所用屏幕的可见区域，则保持尺寸不变，平移回屏幕内。
    public static func frame(anchorWindow: CGRect?,
                             screenVisibleFrame: CGRect,
                             panelSize: CGSize,
                             inset: CGFloat = 12,
                             screenMargin: CGFloat = 8) -> CGRect {
        let size = panelSize
        var origin: CGPoint
        if let anchor = anchorWindow, !anchor.isNull, !anchor.isEmpty {
            origin = CGPoint(x: anchor.maxX - size.width - inset,
                             y: anchor.maxY - size.height - inset)
        } else {
            origin = CGPoint(x: screenVisibleFrame.maxX - size.width - inset,
                             y: screenVisibleFrame.maxY - size.height - inset)
        }

        let safe = screenVisibleFrame.insetBy(dx: screenMargin, dy: screenMargin)
        let minX = safe.minX
        let maxX = max(minX, safe.maxX - size.width)
        let minY = safe.minY
        let maxY = max(minY, safe.maxY - size.height)
        origin.x = min(max(origin.x, minX), maxX)
        origin.y = min(max(origin.y, minY), maxY)
        return CGRect(origin: origin, size: size)
    }

    /// CGWindowList 返回的是以主屏左上角为原点的坐标，转换为 AppKit 的左下角坐标系。
    public static func screenRect(fromCGWindowBounds bounds: CGRect,
                                  primaryScreenHeight: CGFloat) -> CGRect {
        CGRect(x: bounds.minX,
               y: primaryScreenHeight - bounds.maxY,
               width: bounds.width,
               height: bounds.height)
    }

    /// 按交集面积选择锚定窗口所在的屏幕；没有锚定窗口时用鼠标所在屏幕。
    public static func bestScreenIndex(anchorWindow: CGRect?,
                                       screenFrames: [CGRect],
                                       mouseLocation: CGPoint? = nil) -> Int? {
        if let anchor = anchorWindow, !anchor.isNull, !anchor.isEmpty {
            var bestIndex: Int?
            var bestArea: CGFloat = 0
            for (index, frame) in screenFrames.enumerated() {
                let intersection = frame.intersection(anchor)
                if !intersection.isNull, !intersection.isEmpty {
                    let area = intersection.width * intersection.height
                    if area > bestArea {
                        bestArea = area
                        bestIndex = index
                    }
                }
            }
            if let bestIndex { return bestIndex }
        }
        if let mouse = mouseLocation,
           let index = screenFrames.firstIndex(where: { $0.contains(mouse) }) {
            return index
        }
        return nil
    }
}
