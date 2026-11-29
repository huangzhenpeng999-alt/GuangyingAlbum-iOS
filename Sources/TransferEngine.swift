import Foundation
import Network
import Photos
import UIKit

final class TransferEngine: ObservableObject {
    @Published var isSending = false
    @Published var sendTitle = ""
    @Published var sendProgress: Double = 0
    @Published var sendDetail = ""

    @Published var receiverStatus = "等待启动..."
    @Published var receiveProgress: Double = 0
    @Published var receiveDetail = "暂无正在接收的照片"
    @Published var receiveLogs: [String] = ["已自动保存到系统相册的照片记录："]

    private var cancelFlag = false
    private var listener: NWListener?

    func cancelSend() {
        cancelFlag = true
    }

    // MARK: - 发送端（兼容 Android 接收协议）
    func sendItems(
        _ selected: [MediaAssetItem],
        host: String,
        port: UInt16,
        deviceName: String,
        maxBytesPerSec: Int64,
        onItemDone: @escaping (MediaAssetItem) -> Void,
        onFinished: @escaping (Int, String?) -> Void
    ) {
        cancelFlag = false
        DispatchQueue.main.async {
            self.isSending = true
            self.sendProgress = 0
        }

        DispatchQueue.global(qos: .userInitiated).async {
            var completed = 0
            let sock = socket(AF_INET, SOCK_STREAM, 0)
            guard sock >= 0 else {
                self.finishSend(completed: 0, err: "创建 Socket 失败", onFinished: onFinished)
                return
            }
            defer { close(sock) }

            var addr = sockaddr_in()
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = port.bigEndian
            inet_pton(AF_INET, host, &addr.sin_addr)

            let connRes = withUnsafePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    connect(sock, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
            guard connRes == 0 else {
                self.finishSend(completed: 0, err: "无法连接到 \(host):\(port)", onFinished: onFinished)
                return
            }

            let tempDir = FileManager.default.temporaryDirectory
            for (idx, item) in selected.enumerated() {
                if self.cancelFlag {
                    self.finishSend(completed: completed, err: "已暂停传输（进度已保存，可断点续传）", onFinished: onFinished)
                    return
                }

                // 1. CHECK 断点偏移
                self.writeAll(sock: sock, data: Data("CHECK\n\(item.transferKey)\n\(item.size)\n".utf8))
                guard let checkLine = self.readLine(sock: sock) else {
                    self.finishSend(completed: completed, err: "连接已断开", onFinished: onFinished)
                    return
                }
                if checkLine == "DONE" {
                    TransferStore.shared.upsertSent(key: item.transferKey, device: deviceName, status: .sent, transferred: item.size, total: item.size)
                    completed += 1
                    DispatchQueue.main.async { onItemDone(item) }
                    continue
                }
                var offset: Int64 = 0
                if checkLine == "OFFSET", let offStr = self.readLine(sock: sock), let v = Int64(offStr) {
                    offset = v
                }

                // 2. 导出本地临时文件用于流式分片发送
                let tempFile = tempDir.appendingPathComponent("tx_\(UUID().uuidString)_\(item.displayName)")
                defer { try? FileManager.default.removeItem(at: tempFile) }

                let exportSem = DispatchSemaphore(value: 0)
                var exportErr: Error?
                let reqOpts = PHAssetResourceRequestOptions()
                reqOpts.isNetworkAccessAllowed = true
                PHAssetResourceManager.default().writeData(for: item.resource, toFile: tempFile, options: reqOpts) { err in
                    exportErr = err
                    exportSem.signal()
                }
                exportSem.wait()
                if let e = exportErr {
                    self.finishSend(completed: completed, err: "读取相册文件失败: \(e.localizedDescription)", onFinished: onFinished)
                    return
                }

                // 3. 发送 SEND 头
                let header = "SEND\n\(item.transferKey)\n\(item.displayName)\n\(item.mimeType)\n\(item.dateTakenMs)\n\(item.size)\n\(offset)\n"
                self.writeAll(sock: sock, data: Data(header.utf8))

                guard let fh = try? FileHandle(forReadingFrom: tempFile) else {
                    self.finishSend(completed: completed, err: "无法打开文件", onFinished: onFinished)
                    return
                }
                defer { try? fh.close() }
                try? fh.seek(toOffset: UInt64(offset))

                var sent = offset
                let chunkSize = (maxBytesPerSec > 0 && maxBytesPerSec <= 2 * 1024 * 1024) ? 32 * 1024 : 128 * 1024
                let startTime = Date()
                var winStart = Date()
                var winBytes: Int64 = 0

                while !self.cancelFlag {
                    let chunk = fh.readData(ofLength: chunkSize)
                    if chunk.isEmpty { break }
                    if !self.writeAll(sock: sock, data: chunk) {
                        self.finishSend(completed: completed, err: "发送中断，已记录断点", onFinished: onFinished)
                        return
                    }
                    sent += Int64(chunk.count)
                    winBytes += Int64(chunk.count)

                    if maxBytesPerSec > 0 {
                        let elapsedMs = Date().timeIntervalSince(winStart) * 1000.0
                        let expectedMs = Double(winBytes * 1000) / Double(maxBytesPerSec)
                        if expectedMs > elapsedMs {
                            Thread.sleep(forTimeInterval: min(1.0, (expectedMs - elapsedMs) / 1000.0))
                        }
                        if Date().timeIntervalSince(winStart) >= 1.0 {
                            winStart = Date()
                            winBytes = 0
                        }
                    }

                    let pct = item.size > 0 ? Double(sent) / Double(item.size) : 0
                    let speed = Double(sent - offset) / max(0.05, Date().timeIntervalSince(startTime)) / (1024 * 1024)
                    DispatchQueue.main.async {
                        self.sendTitle = "正在传输 (\(idx + 1)/\(selected.count)): \(item.displayName)"
                        self.sendProgress = pct
                        self.sendDetail = String(format: "%d%%  ·  %.1f MB/s", Int(pct * 100), speed)
                    }
                }

                if self.cancelFlag {
                    TransferStore.shared.upsertSent(key: item.transferKey, device: deviceName, status: .partial, transferred: sent, total: item.size)
                    self.finishSend(completed: completed, err: "已暂停传输（进度已保存，下次可断点续传）", onFinished: onFinished)
                    return
                }

                guard let resp = self.readLine(sock: sock), resp == "OK" else {
                    self.finishSend(completed: completed, err: "接收端确认失败", onFinished: onFinished)
                    return
                }
                TransferStore.shared.upsertSent(key: item.transferKey, device: deviceName, status: .sent, transferred: item.size, total: item.size)
                completed += 1
                DispatchQueue.main.async { onItemDone(item) }
            }

            _ = self.writeAll(sock: sock, data: Data("QUIT\n".utf8))
            self.finishSend(completed: completed, err: nil, onFinished: onFinished)
        }
    }

    private func finishSend(completed: Int, err: String?, onFinished: @escaping (Int, String?) -> Void) {
        DispatchQueue.main.async {
            self.isSending = false
            onFinished(completed, err)
        }
    }

    // MARK: - 接收端（Bonjour 广播 + 直接存入 iPhone 系统相册）
    func startReceiver() {
        stopReceiver()
        do {
            let params = NWParameters.tcp
            let l = try NWListener(using: params, on: NWEndpoint.Port(rawValue: LanDiscovery.defaultPort)!)
            let name = "PhotoSync-iPhone-\(UIDevice.current.name)"
            l.service = NWListener.Service(name: name, type: LanDiscovery.serviceType)
            l.stateUpdateHandler = { state in
                DispatchQueue.main.async {
                    switch state {
                    case .ready:
                        self.receiverStatus = "接收服务已就绪，等待连接..."
                    case .failed(let e):
                        self.receiverStatus = "接收服务异常: \(e.localizedDescription)"
                    default:
                        break
                    }
                }
            }
            l.newConnectionHandler = { conn in
                conn.start(queue: DispatchQueue.global(qos: .userInitiated))
                self.handleIncomingConnection(conn)
            }
            l.start(queue: DispatchQueue.global(qos: .userInitiated))
            listener = l
        } catch {
            DispatchQueue.main.async {
                self.receiverStatus = "启动接收服务失败: \(error.localizedDescription)"
            }
        }
    }

    func stopReceiver() {
        listener?.cancel()
        listener = nil
    }

    private func handleIncomingConnection(_ conn: NWConnection) {
        // 使用简单缓冲读取换行与定长分片
        var buffer = Data()
        let partialDir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("partial_transfers")
        try? FileManager.default.createDirectory(at: partialDir, withIntermediateDirectories: true)

        func readNextLine(_ completion: @escaping (String?) -> Void) {
            if let range = buffer.firstRange(of: Data([0x0A])) {
                let lineData = buffer.subdata(in: 0..<range.lowerBound)
                buffer.removeSubrange(0..<range.upperBound)
                let str = String(data: lineData, encoding: .utf8)?.trimmingCharacters(in: .newlines)
                completion(str)
                return
            }
            conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, isComplete, err in
                if let d = data, !d.isEmpty {
                    buffer.append(d)
                    readNextLine(completion)
                } else if isComplete || err != nil {
                    completion(nil)
                }
            }
        }

        func receiveExact(bytes remaining: Int64, to handle: FileHandle, total: Int64, fileName: String, writtenSoFar: Int64, completion: @escaping (Bool) -> Void) {
            if remaining <= 0 {
                completion(true)
                return
            }
            if !buffer.isEmpty {
                let take = Int(min(Int64(buffer.count), remaining))
                let chunk = buffer.prefix(take)
                buffer.removeFirst(take)
                handle.write(chunk)
                let nowWritten = writtenSoFar + Int64(take)
                let pct = total > 0 ? Double(nowWritten) / Double(total) : 0
                DispatchQueue.main.async {
                    self.receiveProgress = pct
                    self.receiveDetail = "正在接收: \(fileName) (\(Int(pct * 100))%)"
                }
                receiveExact(bytes: remaining - Int64(take), to: handle, total: total, fileName: fileName, writtenSoFar: nowWritten, completion: completion)
                return
            }
            conn.receive(minimumIncompleteLength: 1, maximumLength: 131072) { data, _, isComplete, err in
                guard let d = data, !d.isEmpty else {
                    completion(false)
                    return
                }
                buffer.append(d)
                receiveExact(bytes: remaining, to: handle, total: total, fileName: fileName, writtenSoFar: writtenSoFar, completion: completion)
            }
        }

        func loopCommand() {
            readNextLine { cmd in
                guard let cmd = cmd else {
                    conn.cancel()
                    return
                }
                if cmd == "CHECK" {
                    readNextLine { key in
                        readNextLine { sizeStr in
                            guard let key = key, let total = Int64(sizeStr ?? "0") else { conn.cancel(); return }
                            if TransferStore.shared.isReceived(key) {
                                conn.send(content: Data("DONE\n".utf8), completion: .contentProcessed { _ in loopCommand() })
                            } else {
                                let safe = key.replacingOccurrences(of: "[^a-zA-Z0-9._-]", with: "_", options: .regularExpression)
                                let partURL = partialDir.appendingPathComponent("\(safe).part")
                                let existing = (try? FileManager.default.attributesOfItem(atPath: partURL.path)[.size] as? Int64) ?? 0
                                let offset = min(existing, total)
                                conn.send(content: Data("OFFSET\n\(offset)\n".utf8), completion: .contentProcessed { _ in loopCommand() })
                            }
                        }
                    }
                } else if cmd == "SEND" {
                    readNextLine { key in
                        readNextLine { fileName in
                            readNextLine { mime in
                                readNextLine { _ in
                                    readNextLine { totalStr in
                                        readNextLine { offsetStr in
                                            guard let key = key, let fileName = fileName, let mime = mime,
                                                  let total = Int64(totalStr ?? "0"), let offset = Int64(offsetStr ?? "0") else {
                                                conn.cancel(); return
                                            }
                                            let safe = key.replacingOccurrences(of: "[^a-zA-Z0-9._-]", with: "_", options: .regularExpression)
                                            let partURL = partialDir.appendingPathComponent("\(safe).part")
                                            if !FileManager.default.fileExists(atPath: partURL.path) {
                                                FileManager.default.createFile(atPath: partURL.path, contents: nil)
                                            }
                                            guard let fh = try? FileHandle(forUpdating: partURL) else {
                                                conn.cancel(); return
                                            }
                                            try? fh.seek(toOffset: UInt64(offset))
                                            receiveExact(bytes: total - offset, to: fh, total: total, fileName: fileName, writtenSoFar: offset) { ok in
                                                try? fh.close()
                                                if ok {
                                                    let isVid = mime.lowercased().hasPrefix("video/")
                                                    let finalURL = partialDir.appendingPathComponent(fileName)
                                                    try? FileManager.default.removeItem(at: finalURL)
                                                    try? FileManager.default.moveItem(at: partURL, to: finalURL)
                                                    PhotoManager.saveReceivedFileToPhotos(fileURL: finalURL, isVideo: isVid) { saved in
                                                        try? FileManager.default.removeItem(at: finalURL)
                                                        if saved {
                                                            TransferStore.shared.markReceived(key)
                                                            DispatchQueue.main.async {
                                                                self.receiveProgress = 1.0
                                                                self.receiveDetail = "已存入系统相册: \(fileName)"
                                                                let mb = String(format: "%.2f MB", Double(total) / (1024.0 * 1024.0))
                                                                self.receiveLogs.append("✓ \(fileName) (\(mb)) -> 已入相册")
                                                            }
                                                            conn.send(content: Data("OK\n".utf8), completion: .contentProcessed { _ in loopCommand() })
                                                        } else {
                                                            conn.send(content: Data("ERR\nSaveFailed\n".utf8), completion: .contentProcessed { _ in loopCommand() })
                                                        }
                                                    }
                                                } else {
                                                    conn.cancel()
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                } else {
                    conn.cancel()
                }
            }
        }
        loopCommand()
    }

    private func writeAll(sock: Int32, data: Data) -> Bool {
        return data.withUnsafeBytes { ptr -> Bool in
            guard let base = ptr.baseAddress else { return false }
            var totalSent = 0
            while totalSent < data.count {
                let n = send(sock, base.advanced(by: totalSent), data.count - totalSent, 0)
                if n <= 0 { return false }
                totalSent += n
            }
            return true
        }
    }

    private func readLine(sock: Int32) -> String? {
        var bytes = [UInt8]()
        var ch: UInt8 = 0
        while true {
            let n = recv(sock, &ch, 1, 0)
            if n <= 0 { return bytes.isEmpty ? nil : String(bytes: bytes, encoding: .utf8) }
            if ch == 0x0A { break }
            if ch != 0x0D { bytes.append(ch) }
        }
        return String(bytes: bytes, encoding: .utf8)
    }
}
