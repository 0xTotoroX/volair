// [INPUT] 图床收到的 UTF-8 XML 原始字节。
// [OUTPUT] 通过静态图形白名单后保留原文，不解析外部实体，不执行或重写源码。
// [POS] HostImage 在上传、下载、历史核验与本机预览前的 SVG 校验。
// [PROTOCOL] 新增元素、属性或 CSS 语法时同步核对外部引用、脚本和资源消耗测试。
import Foundation

public enum StaticSVG {
    public static func validate(_ data: Data) throws {
        try SVGValidator.validate(data)
    }
}

private final class SVGValidator: NSObject, XMLParserDelegate {
    private static let elements: Set<String> = [
        "svg", "title", "desc", "g", "defs", "path", "rect", "line", "polyline", "polygon", "circle",
        "ellipse", "text", "tspan", "marker", "linearGradient", "radialGradient", "stop", "clipPath", "style",
    ]
    private static let presentation: Set<String> = [
        "fill", "fill-rule", "fill-opacity", "stroke", "stroke-opacity", "stroke-width", "stroke-linecap",
        "stroke-linejoin", "stroke-miterlimit", "stroke-dasharray", "stroke-dashoffset", "opacity", "color",
        "stop-color", "stop-opacity", "font", "font-family", "font-size", "font-style", "font-weight",
        "text-anchor", "text-decoration", "letter-spacing", "word-spacing", "dominant-baseline", "alignment-baseline",
        "marker-start", "marker-mid", "marker-end", "clip-path", "clip-rule", "vector-effect", "paint-order",
    ]
    private static let attributes: Set<String> = [
        "version", "id", "class", "role", "aria-label", "aria-labelledby", "aria-hidden", "aria-describedby",
        "width", "height", "viewBox", "preserveAspectRatio", "transform", "x", "y", "x1", "y1", "x2", "y2",
        "cx", "cy", "r", "rx", "ry", "fx", "fy", "dx", "dy", "d", "points", "pathLength", "rotate",
        "textLength", "lengthAdjust", "xml:space", "markerWidth", "markerHeight", "markerUnits", "orient",
        "refX", "refY", "offset", "gradientUnits", "gradientTransform", "spreadMethod", "clipPathUnits",
    ]

    private var depth = 0
    private var nodes = 0
    private var failed = false
    private var css: String?

    static func validate(_ data: Data) throws {
        guard data.count <= 2 * 1024 * 1024, let xml = String(data: data, encoding: .utf8),
            !xml.utf8.contains(0), !xml.contains("<!")
        else { throw ImageFailure.svg }
        // 仅接受普通 XML 声明。限制编码，避免客户端和解析器以不同方式解释同一份字节。
        let body = xml.drop(while: { $0 == "\u{feff}" })
        let declaration = body.prefixMatch(
            of:
                /<\?xml\s+version\s*=\s*["']1\.0["'](?:\s+encoding\s*=\s*["'][uU][tT][fF]-8["'])?(?:\s+standalone\s*=\s*["'](?:yes|no)["'])?\s*\?>/
        )
        guard !body[(declaration?.range.upperBound ?? body.startIndex)...].contains("<?") else {
            throw ImageFailure.svg
        }
        let delegate = SVGValidator()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.shouldResolveExternalEntities = false
        parser.externalEntityResolvingPolicy = .never
        guard parser.parse(), !delegate.failed, delegate.depth == 0, delegate.nodes > 0 else { throw ImageFailure.svg }
    }

    private static func dimension(_ value: String?) -> Double? {
        guard let value else { return nil }
        let raw = value.hasSuffix("px") ? String(value.dropLast(2)) : value
        return Double(raw)
    }

    private static func bounds(_ attrs: [String: String]) -> Bool {
        var box: [Double] = []
        if let value = attrs["viewBox"] {
            let fields = value.split { $0.isWhitespace || $0 == "," }
            box = fields.compactMap { Double($0) }
            guard fields.count == 4, box.count == 4, box.allSatisfy(\.isFinite), box[2] > 0, box[3] > 0 else {
                return false
            }
        }
        func size(_ key: String, _ i: Int) -> Double? {
            if attrs[key] == nil || attrs[key] == "100%" { return box.isEmpty ? nil : box[i] }
            return dimension(attrs[key])
        }
        guard let w = size("width", 2), let h = size("height", 3) else { return false }
        return w > 0 && h > 0 && w <= 16384 && h <= 16384 && w * h <= 40_000_000
    }

    // 只允许静态颜色、字体、数值、变量和图内引用。拒绝 CSS 转义、注释、外部 URL 和未知函数。
    private static func value(_ text: String) -> Bool {
        guard text.utf8.count <= 2048 else { return false }
        let plain = text.replacing(
            /url\(#[a-zA-Z_][a-zA-Z0-9_.-]*\)|var\(--[a-zA-Z0-9_-]+\)|(?:rgb|rgba|hsl|hsla)\([0-9.,% +\-]+\)/, with: " "
        )
        return plain.wholeMatch(of: /[\p{L}\p{N}\s#"%',._+\-]+/) != nil
    }

    private static func declarations(_ text: String) -> Bool {
        text.split(separator: ";").allSatisfy { part in
            if part.allSatisfy(\.isWhitespace) { return true }
            guard let separator = part.firstIndex(of: ":") else { return false }
            let key = part[..<separator].trimmingCharacters(in: .whitespacesAndNewlines)
            return (presentation.contains(key) || key.wholeMatch(of: /--[a-zA-Z0-9_-]+/) != nil)
                && value(String(part[part.index(after: separator)...]))
        }
    }

    private static func styleSheet(_ text: String, allowMedia: Bool = true) -> Bool {
        var rest = text[...]
        while !rest.isEmpty {
            rest = rest.drop(while: \.isWhitespace)
            if rest.isEmpty { return true }
            guard let open = rest.firstIndex(of: "{") else { return false }
            let selector = rest[..<open].trimmingCharacters(in: .whitespacesAndNewlines)
            rest = rest[rest.index(after: open)...]
            if allowMedia && selector.wholeMatch(of: /@media\s*\(prefers-color-scheme:\s*(dark|light)\)/) != nil {
                guard let inner = rest.firstIndex(of: "}"),
                    let end = rest[rest.index(after: inner)...].firstIndex(of: "}"),
                    styleSheet(String(rest[..<end]), allowMedia: false)
                else { return false }
                rest = rest[rest.index(after: end)...]
            } else {
                guard selector == ":root" || selector.wholeMatch(of: /[a-zA-Z0-9_.#,\s\-]+/) != nil,
                    let end = rest.firstIndex(of: "}"), declarations(String(rest[..<end]))
                else { return false }
                rest = rest[rest.index(after: end)...]
            }
        }
        return true
    }

    private func reject(_ parser: XMLParser) {
        failed = true
        parser.abortParsing()
    }

    func parser(
        _ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
        attributes attrs: [String: String] = [:]
    ) {
        nodes += 1
        depth += 1
        guard nodes <= 20000, depth <= 64, css == nil, Self.elements.contains(name) else { return reject(parser) }
        if depth == 1 {
            guard name == "svg", attrs["xmlns"] == "http://www.w3.org/2000/svg", Self.bounds(attrs) else {
                return reject(parser)
            }
        } else if name == "svg" {
            return reject(parser)
        }
        for (key, text) in attrs {
            if depth == 1 && key == "xmlns" { continue }
            if depth == 1 && key == "xmlns:xlink" && text == "http://www.w3.org/1999/xlink" { continue }
            if name == "style" && key == "type" && text == "text/css" { continue }
            if Self.attributes.contains(key) { continue }
            if Self.presentation.contains(key) && Self.value(text) { continue }
            if key == "style" && text.utf8.count <= 8192 && Self.declarations(text) { continue }
            return reject(parser)
        }
        if name == "style" { css = "" }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if css != nil {
            css?.append(string)
            if (css?.utf8.count ?? 0) > 65536 { reject(parser) }
        }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        depth -= 1
        if name == "style" {
            guard let css, Self.styleSheet(css) else { return reject(parser) }
            self.css = nil
        }
    }
}
