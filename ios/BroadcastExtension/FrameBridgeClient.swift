//
//  FrameBridgeClient.swift
//  LongShot Pro Broadcast Extension
//
//  通过 127.0.0.1 TCP 把抽帧发给主 App。
//  不用 App Group（免费签名下为 nil）。
//

import Foundation
import Network

final class FrameBridgeClient {
    private var connection: NWConnection?
    private let queue = DispatchQueue(label: "com.adas.longshot.framebridge", qos: .userInitiated)

    func connect() {
        connection = NWConnection(host: NWEndpoint.Host(FrameProtocol.host),
                                  port: NWEndpoint.Port(integerLiteral: FrameProtocol.port),
                                  using: .tcp)
        connection?.stateUpdateHandler = { state in
            if case .failed(let e) = state { print("framebridge failed: \(e)") }
        }
        connection?.start(queue: queue)
    }

    func send(imageData: Data) {
        let packet = FrameProtocol.pack(type: .image, payload: imageData)
        connection?.send(content: packet, completion: .contentProcessed { error in
            if let e = error { print("send error: \(e)") }
        })
    }

    func sendEnd() {
        let packet = FrameProtocol.pack(type: .end, payload: Data())
        connection?.send(content: packet, completion: .contentProcessed { _ in
            self.connection?.cancel()
            self.connection = nil
        })
    }

    func disconnect() {
        connection?.cancel()
        connection = nil
    }
}
