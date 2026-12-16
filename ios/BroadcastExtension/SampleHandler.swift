//
//  SampleHandler.swift
//  LongShot Pro Broadcast Extension
//
//  ReplayKit 录屏抽帧：把视频帧下采样成 64×64 灰度签名做粗筛，
//  只在画面确实推进时把该帧的紧凑 JPEG 通过 127.0.0.1 发给主 App。
//
//  ⚠️ 内存红线：扩展常驻内存约 50MB，严禁在此累积全分辨率帧或做拼接。
//  ⚠️ 免费 Apple ID 侧载下 App Group 为 nil，只能用本地回环 TCP。
//

import ReplayKit
import CoreImage
import UIKit

class SampleHandler: RPBroadcastSampleHandler {

    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    private var client: FrameBridgeClient?
    private var lastSignature: [UInt8]?
    private var lastSentTime: CFTimeInterval = 0
    private let minInterval: CFTimeInterval = 0.35   // 最快 0.35 秒发一帧，防止刷屏

    private let signatureSize = 64
    private let similarityThreshold: Float = 0.92   // 相似度高于此值视为画面没动

    override func broadcastStarted(withSetupInfo setupInfo: [String : NSObject]?) {
        client = FrameBridgeClient()
        client?.connect()
    }

    override func broadcastPaused() {}

    override func broadcastResumed() {}

    override func broadcastFinished() {
        client?.sendEnd()
        client?.disconnect()
        client = nil
        lastSignature = nil
    }

    override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer,
                                      with sampleBufferType: RPSampleBufferType) {
        guard sampleBufferType == .video else { return }
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }

        let now = CFAbsoluteTimeGetCurrent()
        guard now - lastSentTime >= minInterval else { return }

        // 1) 生成低成本 64×64 灰度签名（autoReleasePool 及时释放）
        autoreleasepool {
            guard let sig = makeSignature(pixelBuffer) else { return }
            if let last = lastSignature, similarity(sig, last) > similarityThreshold {
                return   // 画面几乎没动，跳过
            }
            lastSignature = sig

            // 2) 只把选中的帧编码成紧凑 JPEG（丢掉 alpha，降低内存与体积）
            guard let jpeg = encodeJPEG(pixelBuffer) else { return }
            client?.send(imageData: jpeg)
            lastSentTime = now
        }
    }

    /// 64×64 灰度签名：vDSP 可用在这里做加速，此处用 Swift 循环保持零依赖
    private func makeSignature(_ pixel: CVPixelBuffer) -> [UInt8]? {
        guard CVPixelBufferLockBaseAddress(pixel, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(pixel, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pixel) else { return nil }
        let w = CVPixelBufferGetWidth(pixel)
        let h = CVPixelBufferGetHeight(pixel)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(pixel)
        let src = base.assumingMemoryBound(to: UInt8.self)

        var out = [UInt8](repeating: 0, count: signatureSize * signatureSize)
        let stepX = max(1, w / signatureSize)
        let stepY = max(1, h / signatureSize)
        for y in 0..<signatureSize {
            let sy = y * stepY
            for x in 0..<signatureSize {
                let sx = x * stepX
                let idx = sy * bytesPerRow + sx * 4
                // BGRA → 亮度近似
                let b = UInt16(src[idx])
                let g = UInt16(src[idx + 1])
                let r = UInt16(src[idx + 2])
                let luma = (b * 29 + g * 150 + r * 77) >> 8
                out[y * signatureSize + x] = UInt8(luma)
            }
        }
        return out
    }

    private func similarity(_ a: [UInt8], _ b: [UInt8]) -> Float {
        guard a.count == b.count else { return 0 }
        var diff: Float = 0
        for i in 0..<a.count {
            let d = abs(Int(a[i]) - Int(b[i]))
            diff += Float(d)
        }
        let avg = diff / Float(a.count)
        return 1 - avg / 255
    }

    /// 把当前帧编码为 JPEG（质量 0.7，体积与清晰度平衡）
    private func encodeJPEG(_ pixel: CVPixelBuffer) -> Data? {
        let ciImage = CIImage(cvPixelBuffer: pixel)
        guard let cg = ciContext.createCGImage(ciImage, from: ciImage.extent) else { return nil }
        let ui = UIImage(cgImage: cg)
        return ui.jpegData(compressionQuality: 0.7)
    }
}
