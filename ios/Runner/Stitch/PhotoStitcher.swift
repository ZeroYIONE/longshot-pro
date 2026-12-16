//
//  PhotoStitcher.swift
//  LongShot Pro
//
//  相册选图拼接：按行哈希找重叠 → 固定栏裁除 → 合成 → 落盘。
//

import Foundation
import UIKit
import ImageIO
import UniformTypeIdentifiers

final class PhotoStitcher {
    private let stitcher = RowHashStitcher()

    /// 拼接结果字典（与 Dart StitchResult.fromMap 对应）
    func stitch(paths: [String]) throws -> [String: Any] {
        var images: [UIImage] = []
        for p in paths {
            if let img = UIImage(contentsOfFile: p), let _ = img.cgImage {
                images.append(img)
            }
        }
        guard images.count >= 2 else {
            throw NSError(domain: "PhotoStitcher", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "至少需要 2 张可用图片"])
        }

        let cgs = images.compactMap { $0.cgImage }
        let bars = stitcher.detectFixedBars(cgs[0], cgs[1])
        var warnings: [String] = []

        // 计算合成尺寸：首帧去顶栏，末帧去底栏，中间帧去重叠
        var pieceHeights: [Int] = []
        var overlaps: [Int] = []
        for i in 0..<cgs.count {
            let h = cgs[i].height
            let top = (i == 0) ? bars.top : 0
            let bottom = (i == cgs.count - 1) ? bars.bottom : 0
            var ov = 0
            if i > 0 {
                let m = stitcher.matchDown(cgs[i - 1], cgs[i])
                ov = m.ok ? m.overlap : 0
                if !m.ok { warnings.append("第 \(i + 1) 张接缝证据不足，可能错位") }
            }
            overlaps.append(ov)
            pieceHeights.append(max(0, h - top - bottom - ov))
        }

        let totalH = pieceHeights.reduce(0, +)
        let width = cgs[0].width
        guard totalH > 0 else {
            throw NSError(domain: "PhotoStitcher", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: "拼接后高度无效"])
        }

        guard let ctx = CGContext(data: nil, width: width, height: totalH,
                                  bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else {
            throw NSError(domain: "PhotoStitcher", code: 3,
                          userInfo: [NSLocalizedDescriptionKey: "无法创建画布（可能超出尺寸上限）"])
        }

        var y = 0
        for i in 0..<cgs.count {
            let cg = cgs[i]
            let top = (i == 0) ? bars.top : 0
            let ov = overlaps[i]
            let drawH = pieceHeights[i]
            // 从 cg 中裁掉顶部固定栏和重叠区
            let srcY = top + ov
            guard srcY + drawH <= cg.height, drawH > 0 else { continue }
            if let slice = cg.cropping(to: CGRect(x: 0, y: srcY, width: width, height: drawH)) {
                // CGContext 原点在左下，需要翻转 y
                let destY = totalH - y - drawH
                ctx.draw(slice, in: CGRect(x: 0, y: destY, width: width, height: drawH))
            }
            y += drawH
        }

        guard let outImage = ctx.makeImage() else {
            throw NSError(domain: "PhotoStitcher", code: 4,
                          userInfo: [NSLocalizedDescriptionKey: "生成图片失败"])
        }

        let outPath = NSTemporaryDirectory() + "longshot/stitch_\(Int(Date().timeIntervalSince1970)).png"
        try? FileManager.default.createDirectory(
            at: URL(fileURLWithPath: (outPath as NSString).deletingLastPathComponent),
            withIntermediateDirectories: true)
        guard let dest = CGImageDestinationCreateWithURL(
                URL(fileURLWithPath: outPath) as CFURL,
                UTType.png.identifier as CFString, 1, nil) else {
            throw NSError(domain: "PhotoStitcher", code: 5,
                          userInfo: [NSLocalizedDescriptionKey: "无法写入文件"])
        }
        CGImageDestinationAddImage(dest, outImage, nil)
        CGImageDestinationFinalize(dest)

        return [
            "path": outPath,
            "width": width,
            "height": totalH,
            "frameCount": cgs.count,
            "warnings": warnings
        ]
    }
}
