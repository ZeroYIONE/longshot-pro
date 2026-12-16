//
//  NativeBridge.swift
//  LongShot Pro
//
//  Flutter 与 iOS 原生之间的统一桥接。
//  方法名与 lib/services/native_bridge.dart 完全一致。
//  ⚠️ 免费 Apple ID 侧载下 App Group 恒为 nil，故不使用 App Group。
//

import Foundation
import Flutter
import UIKit
import PhotosUI
import ImageIO
import UniformTypeIdentifiers

class NativeBridge: NSObject {
    static let channelName = "com.adas.longshot/bridge"
    static let eventName = "com.adas.longshot/session_events"

    weak var registrar: FlutterPluginRegistrar?
    var eventSink: FlutterEventSink?
    let stitcher = RowHashStitcher()
    let photoStitcher = PhotoStitcher()
    var loopback: LoopbackServer?

    func configure(registrar: FlutterPluginRegistrar) {
        self.registrar = registrar
        let ch = FlutterMethodChannel(name: NativeBridge.channelName,
                                      binaryMessenger: registrar.messenger)
        ch.setMethodCallHandler { [weak self] call, result in
            self?.handle(call: call, result: result)
        }
        let ev = FlutterEventChannel(name: NativeBridge.eventName,
                                     binaryMessenger: registrar.messenger)
        ev.setStreamHandler(self)
    }

    private func handle(call: FlutterMethodCall, result: @escaping FlutterResult) {
        let args = call.arguments as? [String: Any] ?? [:]
        switch call.method {

        // ---------- 图片检查 / 拼接 ----------
        case "inspectImage":
            guard let path = args["path"] as? String,
                  let img = UIImage(contentsOfFile: path) else {
                result(FlutterError(code: "DECODE_FAIL", message: "无法读取图片", details: nil))
                return
            }
            result(["width": Int(img.size.width * img.scale),
                    "height": Int(img.size.height * img.scale),
                    "createdAt": 0])

        case "stitchPhotos":
            guard let paths = args["paths"] as? [String] else {
                result(FlutterError(code: "NO_PATH", message: "没有图片路径", details: nil))
                return
            }
            do {
                let res = try photoStitcher.stitch(paths: paths)
                result(res)
            } catch {
                result(FlutterError(code: "STITCH_FAIL", message: error.localizedDescription, details: nil))
            }

        // ---------- 录屏抽帧 ----------
        case "startLoopbackServer":
            loopback = LoopbackServer { [weak self] frameCount, height in
                self?.emit(["mode": "liveCapture", "running": true,
                            "frameCount": frameCount, "canvasHeight": height,
                            "direction": "down",
                            "startedAt": Int(Date().timeIntervalSince1970 * 1000)])
            }
            let ok = loopback?.start() ?? false
            result(ok)

        case "getSessionStatus":
            result(["mode": "liveCapture", "running": loopback != nil,
                    "frameCount": loopback?.frameCount ?? 0,
                    "canvasHeight": loopback?.canvasHeight ?? 0,
                    "direction": "down",
                    "startedAt": Int(Date().timeIntervalSince1970 * 1000)])

        case "exportLiveFrames":
            if let res = loopback?.export() {
                result(res)
            } else {
                result(FlutterError(code: "NO_FRAMES",
                                    message: "录屏帧不足 2 帧，无法拼接", details: nil))
            }

        case "stopLoopbackServer":
            loopback = nil
            result(true)

        // ---------- 以下为 Android 专用 ----------
        case "requestCapturePermission", "hasOverlayPermission", "openOverlaySettings",
             "isAccessibilityEnabled", "openAccessibilitySettings",
             "startCapture", "stopCapture", "reverseDirection":
            result(false)   // iOS 无这些能力，返回 false

        // ---------- 导出 ----------
        case "cropLongImage":
            guard let path = args["path"] as? String,
                  let top = args["top"] as? Int,
                  let bottom = args["bottom"] as? Int,
                  let img = UIImage(contentsOfFile: path),
                  let cg = img.cgImage else {
                result(FlutterError(code: "BAD_CROP", message: "裁剪参数无效", details: nil))
                return
            }
            let cutTop = min(top, cg.height - 1)
            let cutBottom = min(bottom, cg.height - cutTop - 1)
            let rect = CGRect(x: 0, y: cutTop, width: cg.width,
                              height: cg.height - cutTop - cutBottom)
            guard let cropped = cg.cropping(to: rect) else {
                result(FlutterError(code: "BAD_CROP", message: "裁剪失败", details: nil))
                return
            }
            let outPath = tempPath("crop_\(Int(Date().timeIntervalSince1970)).png")
            saveCGImage(cropped, to: outPath)
            result(outPath)

        case "saveToGallery":
            guard let path = args["path"] as? String,
                  let img = UIImage(contentsOfFile: path) else {
                result(FlutterError(code: "NO_PATH", message: "图片不存在", details: nil))
                return
            }
            UIImageWriteToSavedPhotosAlbum(img, nil, nil, nil)
            result(path)

        default:
            result(FlutterMethodNotImplemented)
        }
    }

    func emit(_ map: [String: Any]) { eventSink?(map) }

    private func tempPath(_ name: String) -> String {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("longshot", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent(name).path
    }

    private func saveCGImage(_ cg: CGImage, to path: String) {
        guard let ctx = CGContext(data: nil, width: cg.width, height: cg.height,
                                  bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        guard let out = ctx.makeImage(),
              let dest = CGImageDestinationCreateWithURL(
                URL(fileURLWithPath: path) as CFURL,
                UTType.png.identifier as CFString, 1, nil)
        else { return }
        CGImageDestinationAddImage(dest, out, nil)
        CGImageDestinationFinalize(dest)
    }
}

// MARK: - FlutterStreamHandler
extension NativeBridge: FlutterStreamHandler {
    func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
        eventSink = events
        return nil
    }
    func onCancel(withArguments arguments: Any?) -> FlutterError? {
        eventSink = nil
        return nil
    }
}
