//
//  LoopbackServer.swift
//  LongShot Pro
//
//  本地回环 TCP 服务：接收 Broadcast Extension 送来的抽帧，落盘 + 拼接。
//  免费 Apple ID 侧载下 App Group 为 nil，所以用 127.0.0.1 传帧。
//  ⚠️ 切到后台后 socket 可能被挂起，主 App 需播放静音音频保活。
//

import Foundation
import Network
import UIKit
import AVFoundation
import ImageIO
import UniformTypeIdentifiers

final class LoopbackServer {
    private var listener: NWListener?
    private var connection: NWConnection?
    private var buffer = Data()
    private var frames: [CGImage] = []
    private let stitcher = RowHashStitcher()
    private let onUpdate: (Int, Int) -> Void

    var frameCount: Int { frames.count }
    var canvasHeight: Int { frames.reduce(0) { $0 + ($1.height / 2) } } // 粗略估算，避免逐帧解码

    init(onUpdate: @escaping (Int, Int) -> Void) {
        self.onUpdate = onUpdate
    }

    func start() -> Bool {
        do {
            let params = NWParameters.tcp
            params.requiredLocalEndpoint = NWEndpoint.hostPort(
                host: NWEndpoint.Host(FrameProtocol.host),
                port: NWEndpoint.Port(integerLiteral: FrameProtocol.port))
            let l = try NWListener(using: params)
            l.newConnectionHandler = { [weak self] conn in
                self?.accept(conn)
            }
            l.stateUpdateHandler = { state in
                if case .failed(let e) = state { print("loopback failed: \(e)") }
            }
            l.start(queue: .global(qos: .userInitiated))
            listener = l
            startSilenceKeepAlive()
            return true
        } catch {
            print("loopback start error: \(error)")
            return false
        }
    }

    private func accept(_ conn: NWConnection) {
        connection?.cancel()
        connection = conn
        conn.stateUpdateHandler = { [weak self] state in
            if case .ready = state { self?.receive() }
        }
        conn.start(queue: .global(qos: .userInitiated))
    }

    private func receive() {
        connection?.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isDone, error in
            guard let self = self else { return }
            if let d = data, !d.isEmpty {
                self.buffer.append(d)
                self.drain()
            }
            if isDone || error != nil {
                self.finish()
            } else {
                self.receive()
            }
        }
    }

    private func drain() {
        while let frame = FrameProtocol.unpack(&buffer) {
            switch frame.type {
            case .image:
                if let img = UIImage(data: frame.payload), let cg = img.cgImage {
                    frames.append(cg)
                    onUpdate(frames.count, canvasHeight)
                }
            case .end:
                finish()
            }
        }
    }

    /// 拼接所有帧并落盘（供「完成拼接」按钮调用）
    func export() -> [String: Any]? {
        guard frames.count >= 2 else { return nil }
        var warnings: [String] = []
        var pieces: [CGImage] = []
        var prev: CGImage?
        for cg in frames {
            if let p = prev {
                let m = stitcher.matchDown(p, cg)
                if !m.ok { warnings.append("接缝证据不足") }
                let cut = m.ok ? m.overlap : 0
                if let slice = cg.cropping(
                    to: CGRect(x: 0, y: cut, width: cg.width, height: cg.height - cut)) {
                    pieces.append(slice)
                }
            } else {
                pieces.append(cg)
            }
            prev = cg
        }
        guard let first = pieces.first else { return nil }
        let totalH = pieces.reduce(0) { $0 + $1.height }
        guard let ctx = CGContext(data: nil, width: first.width, height: totalH,
                                  bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        var y = 0
        for p in pieces {
            ctx.draw(p, in: CGRect(x: 0, y: totalH - y - p.height,
                                   width: p.width, height: p.height))
            y += p.height
        }
        guard let out = ctx.makeImage() else { return nil }
        let path = NSTemporaryDirectory() + "longshot/live_result.png"
        try? FileManager.default.createDirectory(
            at: URL(fileURLWithPath: (path as NSString).deletingLastPathComponent),
            withIntermediateDirectories: true)
        guard let dest = CGImageDestinationCreateWithURL(
                URL(fileURLWithPath: path) as CFURL,
                UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, out, nil)
        CGImageDestinationFinalize(dest)
        return ["path": path, "width": first.width, "height": totalH,
                "frameCount": frames.count, "warnings": warnings]
    }

    private func finish() {
        connection?.cancel()
        connection = nil
        listener?.cancel()
        listener = nil
    }

    /// 播放静音音频，防止切到别的 App 后 socket 被系统挂起
    private var silencePlayer: AVAudioPlayer?
    private func startSilenceKeepAlive() {
        let rate = 44100.0
        let samples = Int(rate * 0.5)
        var data = Data()
        data.append("RIFF".data(using: .ascii)!)
        let fileSize = 36 + samples * 2
        withUnsafeBytes(of: UInt32(fileSize).littleEndian) { data.append(contentsOf: $0) }
        data.append("WAVEfmt ".data(using: .ascii)!)
        withUnsafeBytes(of: UInt32(16).littleEndian) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: UInt16(1).littleEndian) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: UInt16(1).littleEndian) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: UInt32(rate).littleEndian) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: UInt32(rate * 2).littleEndian) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: UInt16(2).littleEndian) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: UInt16(16).littleEndian) { data.append(contentsOf: $0) }
        data.append("data".data(using: .ascii)!)
        withUnsafeBytes(of: UInt32(samples * 2).littleEndian) { data.append(contentsOf: $0) }
        data.append(Data(repeating: 0, count: samples * 2))
        do {
            let p = try AVAudioPlayer(data: data)
            p.numberOfLoops = -1
            p.volume = 0
            p.play()
            silencePlayer = p
        } catch { print("silence keepalive failed: \(error)") }
    }
}
