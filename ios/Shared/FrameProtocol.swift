//
//  FrameProtocol.swift
//  LongShot Pro
//
//  主 App ↔ 录屏扩展 的二进制长度前缀分帧协议。
//  只走 127.0.0.1 本地回环，不连外网。
//
//  帧格式：
//  [4 字节大端长度 N][1 字节类型][N-1 字节负载]
//  类型：1 = PNG 图片；2 = 结束信号（负载为空）
//

import Foundation

enum FrameType: UInt8 {
    case image = 1
    case end = 2
}

enum FrameProtocol {
    static let port: UInt16 = 52890
    static let host = "127.0.0.1"
    static let headerSize = 4

    /// 打包一帧：长度前缀（含 1 字节类型）+ 类型 + 负载
    static func pack(type: FrameType, payload: Data) -> Data {
        var body = Data()
        body.append(type.rawValue)
        body.append(payload)
        var len = UInt32(body.count).bigEndian
        var out = Data(bytes: &len, count: 4)
        out.append(body)
        return out
    }

    /// 从缓冲区解析出一帧（若不足一帧返回 nil）
    static func unpack(_ buffer: inout Data) -> (type: FrameType, payload: Data)? {
        guard buffer.count >= headerSize else { return nil }
        let len = buffer.prefix(4).withUnsafeBytes { $0.load(as: UInt32.self).bigEndian }
        let total = headerSize + Int(len)
        guard buffer.count >= total else { return nil }
        let body = buffer.subdata(in: headerSize..<total)
        buffer.removeSubrange(0..<total)
        guard let t = body.first, let type = FrameType(rawValue: t) else { return nil }
        return (type, body.dropFirst())
    }
}
