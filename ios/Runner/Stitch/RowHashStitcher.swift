//
//  RowHashStitcher.swift
//  LongShot Pro
//
//  行哈希精确拼接内核（Swift 版），算法规格与 Kotlin 版完全一致。
//  截图是无损像素，重叠区域逐行完全一致；把行压缩到 120 个采样点后算
//  64 位 FNV-1a 哈希，真重叠命中几百行，假峰命中几乎为 0。
//
//  注意：本项目不引入 AGPL 依赖；此实现为独立重写，思路参考 MIT 项目。
//

import UIKit
import Accelerate

enum StitchDirection {
    case down   // 新内容在下方
    case up     // 新内容在上方（折返回退）
}

struct RowMatch {
    var overlap: Int      // 重叠行数，0 = 无重叠
    var hitRows: Int      // 命中的内容行数
    var confidence: Float // 0~1
    var deltaY: Int       // 位移，正=向下推进

    var ok: Bool { confidence >= 0.60 && hitRows >= 8 }
}

private struct RowSig {
    var hash: UInt64
    var blank: Bool
}

final class RowHashStitcher {

    private let sampleCols = 120
    private let minOverlap = 24
    private let blankSpread: UInt8 = 8
    private let fnvOffset: UInt64 = 0xcbf29ce484222325
    private let fnvPrime: UInt64 = 0x100000001b3

    /// 计算指定的行区间每一行的特征（CGImage 逐行取像素）
    private func rowSignatures(_ cg: CGImage, from startY: Int, to endY: Int) -> [RowSig] {
        let w = cg.width
        let h = endY - startY
        let maskCols = max(2, Int(Float(w) * 0.03))       // 屏蔽右侧滚动条
        let usableW = w - maskCols
        let step = max(1, usableW / sampleCols)

        var pixels = [UInt32](repeating: 0, count: w * h)
        guard let ctx = makeContext(width: w, height: h, pixels: &pixels) else {
            return Array(repeating: RowSig(hash: fnvOffset, blank: true), count: h)
        }
        ctx.draw(cg, in: CGRect(x: -0, y: -CGFloat(startY), width: w, height: cg.height))

        var out = [RowSig](repeating: RowSig(hash: fnvOffset, blank: true), count: h)
        for y in 0..<h {
            var hash = fnvOffset
            var minV: UInt8 = 255
            var maxV: UInt8 = 0
            var col = 0
            let base = y * w
            while col < usableW {
                let p = pixels[base + col]
                let r = UInt8((p >> 16) & 0xFF)
                let g = UInt8((p >> 8) & 0xFF)
                let b = UInt8(p & 0xFF)
                // 亮度整数近似
                let luma = UInt8((Int(r) * 77 + Int(g) * 150 + Int(b) * 29) >> 8)
                if luma < minV { minV = luma }
                if luma > maxV { maxV = luma }
                hash = (hash ^ UInt64(luma)) &* fnvPrime
                col += step
            }
            out[y] = RowSig(hash: hash, blank: (maxV - minV) <= blankSpread)
        }
        return out
    }

    private func makeContext(width: Int, height: Int, pixels: inout [UInt32]) -> CGContext? {
        let cs = CGColorSpaceCreateDeviceRGB()
        return CGContext(data: &pixels, width: width, height: height,
                         bitsPerComponent: 8, bytesPerRow: width * 4,
                         space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    /// 向下滚动：prev 尾部 与 next 头部 找重叠
    func matchDown(_ prev: CGImage, _ next: CGImage) -> RowMatch {
        let ph = prev.height, nh = next.height
        let ps = rowSignatures(prev, from: 0, to: ph)
        let ns = rowSignatures(next, from: 0, to: nh)
        let maxOv = min(Int(Float(ph) * 0.92), nh)
        guard maxOv >= minOverlap else { return RowMatch(overlap: 0, hitRows: 0, confidence: 0, deltaY: ph) }

        var bestOv = 0, bestScore = 0, bestTotal = 0
        for ov in minOverlap...maxOv {
            var hits = 0, content = 0
            for i in 0..<ov {
                let a = ps[ph - ov + i]
                if a.blank { continue }
                content += 1
                if a.hash == ns[i] { hits += 1 }
            }
            if content == 0 { continue }
            let score = hits - Int(Float(content - hits) * 0.15)
            if score > bestScore { bestScore = score; bestOv = ov; bestTotal = content }
        }
        guard bestTotal > 0 else { return RowMatch(overlap: 0, hitRows: 0, confidence: 0, deltaY: ph) }
        return RowMatch(overlap: bestOv, hitRows: bestScore,
                        confidence: Float(bestScore) / Float(bestTotal),
                        deltaY: ph - bestOv)
    }

    /// 向上滚动 / 折返：prev 头部 与 next 尾部 找重叠
    func matchUp(_ prev: CGImage, _ next: CGImage) -> RowMatch {
        let ph = prev.height, nh = next.height
        let ps = rowSignatures(prev, from: 0, to: ph)
        let ns = rowSignatures(next, from: 0, to: nh)
        let maxOv = min(Int(Float(ph) * 0.92), nh)
        guard maxOv >= minOverlap else { return RowMatch(overlap: 0, hitRows: 0, confidence: 0, deltaY: -ph) }

        var bestOv = 0, bestScore = 0, bestTotal = 0
        for ov in minOverlap...maxOv {
            var hits = 0, content = 0
            for i in 0..<ov {
                let a = ps[i]
                if a.blank { continue }
                content += 1
                if a.hash == ns[nh - ov + i] { hits += 1 }
            }
            if content == 0 { continue }
            let score = hits - Int(Float(content - hits) * 0.15)
            if score > bestScore { bestScore = score; bestOv = ov; bestTotal = content }
        }
        guard bestTotal > 0 else { return RowMatch(overlap: 0, hitRows: 0, confidence: 0, deltaY: -ph) }
        return RowMatch(overlap: bestOv, hitRows: bestScore,
                        confidence: Float(bestScore) / Float(bestTotal),
                        deltaY: -(ph - bestOv))
    }

    /// 双向自动判断：来回滚动时不知道方向，两个都试，取可信的那个
    func matchAny(_ prev: CGImage, _ next: CGImage) -> (match: RowMatch, dir: StitchDirection) {
        let down = matchDown(prev, next)
        let up = matchUp(prev, next)
        if down.ok && (!up.ok || down.confidence >= up.confidence) { return (down, .down) }
        if up.ok { return (up, .up) }
        return down.confidence >= up.confidence ? (down, .down) : (up, .up)
    }

    /// 检测固定顶栏/底栏：两帧顶部（或底部）若干行像素一致即为固定 UI
    func detectFixedBars(_ prev: CGImage, _ next: CGImage, maxCheck: Int = 160) -> (top: Int, bottom: Int) {
        let h = min(prev.height, next.height, maxCheck)
        let a = rowSignatures(prev, from: 0, to: h)
        let b = rowSignatures(next, from: 0, to: h)
        var top = 0
        for i in 0..<h {
            if a[i].hash == b[i].hash { top = i + 1 } else { break }
        }
        let pa = rowSignatures(prev, from: prev.height - h, to: prev.height)
        let pb = rowSignatures(next, from: next.height - h, to: next.height)
        var bottom = 0
        var i = h - 1
        while i >= 0 {
            if pa[i].hash == pb[i].hash { bottom += 1 } else { break }
            i -= 1
        }
        return (min(top, 120), min(bottom, 120))
    }

    /// 画面静止判断（到底 / 用户停手），自动滚动的停止信号
    func isStatic(_ prev: CGImage, _ next: CGImage) -> Bool {
        let m = matchDown(prev, next)
        return m.ok && m.overlap > prev.height * 9 / 10 && abs(m.deltaY) < 12
    }
}
