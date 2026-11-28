// [INPUT]: 应用包内的 StatusIcon.pdf 单色矢量资源。
// [OUTPUT]: 26 × 18 点菜单栏模板图标与 42 点面板居中图标，随系统明暗背景着色。
// [POS]: 菜单栏与面板顶部共用单色展翼标记；应用图标使用同轮廓的钴蓝海鸥。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import AppKit

@MainActor
enum BrandIcon {
    static let template: NSImage = {
        let image = makeStatusMark() ?? loadTemplate(size: 18)
        image.isTemplate = true
        return image
    }()
    static let panelMarkSize: CGFloat = 42
    static let panelMark: NSImage = loadTemplate(size: panelMarkSize)

    private static let markURL = Bundle.main.url(forResource: "StatusIcon", withExtension: "pdf")

    private static func makeStatusMark() -> NSImage? {
        guard let markURL, let document = CGPDFDocument(markURL as CFURL), let page = document.page(at: 1) else {
            return nil
        }
        let bounds = page.getBoxRect(.mediaBox)
        guard !bounds.isEmpty else { return nil }
        var canvas = CGRect(x: 0, y: 0, width: 26, height: 18)
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
            let context = CGContext(consumer: consumer, mediaBox: &canvas, nil)
        else { return nil }

        // 加厚海鸥并沿 PDF 坐标向下移 1 点，使可见重心与相邻图标对齐。
        let drawingRect = canvas.insetBy(dx: 0, dy: -9).offsetBy(dx: 0, dy: -1)
        context.beginPDFPage(nil)
        context.translateBy(x: drawingRect.minX, y: drawingRect.minY)
        context.scaleBy(x: drawingRect.width / bounds.width, y: drawingRect.height / bounds.height)
        context.translateBy(x: -bounds.minX, y: -bounds.minY)
        context.drawPDFPage(page)
        context.endPDFPage()
        context.closePDF()
        return NSImage(data: data as Data)
    }

    private static func loadTemplate(size: CGFloat) -> NSImage {
        let image =
            markURL.flatMap { NSImage(contentsOf: $0) }
            ?? NSImage(systemSymbolName: "v.circle", accessibilityDescription: "Vorsmate") ?? NSImage()
        image.size = NSSize(width: size, height: size)
        image.isTemplate = true
        return image
    }
}
