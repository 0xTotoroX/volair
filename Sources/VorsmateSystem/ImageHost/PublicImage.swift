// [INPUT] 已通过格式、字节数和像素上限检查的图片。
// [OUTPUT] 不含来源元数据的公开副本，保留原图方向、透明度与尺寸。
// [POS] 所有新图床上传在计算公开摘要之前经过此处。
// [PROTOCOL] 未支持的容器或动画失败时不得降级到上传原件。
import Foundation
import ImageIO

extension HostImage {
    func publicCopy() throws -> HostImage {
        // SVG 已通过静态白名单。保留源码字节供后续编辑，禁止转成位图。
        if ext == "svg" { return self }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { throw ImageFailure.format }
        let orientation =
            (CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])?[kCGImagePropertyOrientation]
            as? Int ?? 1
        if orientation == 1 {
            if ext == "png" { return try cleanPNG() }
            if ext == "jpg" { return try cleanJPEG() }
            if ext == "gif" { return try cleanGIF() }
            if ext == "webp" { return try cleanWebP() }
        }
        guard CGImageSourceGetCount(source) == 1,
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let w = properties[kCGImagePropertyPixelWidth] as? Int,
            let h = properties[kCGImagePropertyPixelHeight] as? Int,
            let transformed = CGImageSourceCreateThumbnailAtIndex(
                source, 0,
                [
                    kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: max(w, h),
                    kCGImageSourceCreateThumbnailWithTransform: true,
                ] as CFDictionary)
        else { throw ImageFailure.format }
        let jpg = ext == "jpg"
        let output = NSMutableData()
        guard
            let dest = CGImageDestinationCreateWithData(
                output, jpg ? "public.jpeg" as CFString : "public.png" as CFString, 1, nil)
        else { throw ImageFailure.format }
        CGImageDestinationAddImage(
            dest, transformed, [kCGImageDestinationLossyCompressionQuality: 0.97] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw ImageFailure.format }
        let fresh = try HostImage(output as Data)
        return try jpg ? fresh.cleanJPEG() : fresh.cleanPNG()
    }

    private func cleanPNG() throws -> HostImage {
        var out = Data(data.prefix(8))
        var i = 8
        let allowed: Set<String> = [
            "IHDR", "PLTE", "IDAT", "IEND", "tRNS", "sRGB", "cHRM", "gAMA", "acTL", "fcTL", "fdAT", "sBIT", "bKGD",
        ]
        while i + 12 <= data.count {
            let n = data[i..<(i + 4)].reduce(0) { $0 * 256 + Int($1) }
            let end = i + 12 + n
            guard end <= data.count else { throw ImageFailure.format }
            let name = String(decoding: data[(i + 4)..<(i + 8)], as: UTF8.self)
            if allowed.contains(name) { out.append(data[i..<end]) }
            if name == "IEND" { return try HostImage(out) }
            i = end
        }
        throw ImageFailure.format
    }

    // 保留压缩扫描数据，逐段处理渐进 JPEG 的后续扫描。去除 APP 与 COM，包括缩略图。
    private func cleanJPEG() throws -> HostImage {
        guard data.starts(with: [255, 216]) else { throw ImageFailure.format }
        var out = Data([255, 216])
        var i = 2
        while i + 1 < data.count {
            guard data[i] == 255 else { throw ImageFailure.format }
            if data[i + 1] == 255 {
                i += 1
                continue
            }
            let marker = data[i + 1]
            if marker == 217 {
                out.append(contentsOf: [255, 217])
                return try HostImage(out)
            }
            guard i + 4 <= data.count else { throw ImageFailure.format }
            let n = Int(data[i + 2]) * 256 + Int(data[i + 3])
            let end = i + 2 + n
            guard n >= 2, end <= data.count else { throw ImageFailure.format }
            if !(224...239).contains(marker) && marker != 254 { out.append(data[i..<end]) }
            i = end
            if marker == 218 {
                while i + 1 < data.count {
                    if data[i] != 255 {
                        i += 1
                        continue
                    }
                    if data[i + 1] == 0 || (208...215).contains(data[i + 1]) {
                        i += 2
                        continue
                    }
                    break
                }
                out.append(data[end..<i])
            }
        }
        throw ImageFailure.format
    }

    private func cleanGIF() throws -> HostImage {
        func palette(_ flags: UInt8) -> Int { flags & 128 == 0 ? 0 : 6 << Int(flags & 7) }
        guard data.count >= 13 else { throw ImageFailure.format }
        var i = 13 + palette(data[10])
        var out = Data(data.prefix(i))
        while i < data.count {
            let from = i
            if data[i] == 59 {
                out.append(59)
                return try HostImage(out)
            }
            var keep = true
            if data[i] == 44 {
                guard i + 10 < data.count else { throw ImageFailure.format }
                i += 11 + palette(data[i + 9])
            } else if data[i] == 33, i + 2 < data.count {
                keep =
                    data[i + 1] == 249
                    || (data[i + 1] == 255 && data[i + 2] == 11 && data[(i + 3)...].starts(with: "NETSCAPE2.0".utf8))
                i += 2
            } else {
                throw ImageFailure.format
            }
            while i < data.count && data[i] > 0 { i += Int(data[i]) + 1 }
            guard i < data.count else { throw ImageFailure.format }
            i += 1
            if keep { out.append(data[from..<i]) }
        }
        throw ImageFailure.format
    }

    private func cleanWebP() throws -> HostImage {
        guard data.count >= 12 else { throw ImageFailure.format }
        var i = 12
        var out = Data(data.prefix(12))
        while i + 8 <= data.count {
            let name = String(decoding: data[i..<(i + 4)], as: UTF8.self)
            let n = data[(i + 4)..<(i + 8)].reversed().reduce(0) { $0 * 256 + Int($1) }
            let end = i + 8 + n + n % 2
            guard end <= data.count else { throw ImageFailure.format }
            if ["VP8 ", "VP8L", "VP8X", "ALPH", "ANIM", "ANMF"].contains(name) {
                let start = out.count
                out.append(data[i..<end])
                if name == "VP8X" {
                    guard n == 10 else { throw ImageFailure.format }
                    out[start + 8] &= 0x12
                }
            }
            i = end
        }
        let size = out.count - 8
        for j in 0..<4 { out[4 + j] = UInt8(truncatingIfNeeded: size >> (8 * j)) }
        return try HostImage(out)
    }
}
