import Foundation

struct SentRecord: Codable {
    let transferKey: String
    let targetDevice: String
    let status: TransferStatus
    let transferredBytes: Int64
    let totalBytes: Int64
}

final class TransferStore {
    static let shared = TransferStore()
    private let sentKey = "guangying_sent_records_v1"
    private let recvKey = "guangying_recv_records_v1"
    private let lock = NSLock()

    private var sentCache: [String: SentRecord] = [:]
    private var recvSet: Set<String> = []

    private init() {
        if let data = UserDefaults.standard.data(forKey: sentKey),
           let decoded = try? JSONDecoder().decode([String: SentRecord].self, from: data) {
            sentCache = decoded
        }
        if let arr = UserDefaults.standard.stringArray(forKey: recvKey) {
            recvSet = Set(arr)
        }
    }

    private func compositeKey(_ key: String, _ device: String) -> String {
        "\(device)||\(key)"
    }

    func upsertSent(key: String, device: String, status: TransferStatus, transferred: Int64, total: Int64) {
        lock.lock()
        defer { lock.unlock() }
        let rec = SentRecord(transferKey: key, targetDevice: device, status: status, transferredBytes: transferred, totalBytes: total)
        sentCache[compositeKey(key, device)] = rec
        if let data = try? JSONEncoder().encode(sentCache) {
            UserDefaults.standard.set(data, forKey: sentKey)
        }
    }

    func getRecords(for device: String?) -> [String: SentRecord] {
        lock.lock()
        defer { lock.unlock() }
        var out: [String: SentRecord] = [:]
        for (_, rec) in sentCache {
            if let dev = device, !dev.isEmpty, rec.targetDevice != dev { continue }
            if let old = out[rec.transferKey] {
                if rec.status.rawValue >= old.status.rawValue {
                    out[rec.transferKey] = rec
                }
            } else {
                out[rec.transferKey] = rec
            }
        }
        return out
    }

    func isReceived(_ key: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return recvSet.contains(key)
    }

    func markReceived(_ key: String) {
        lock.lock()
        defer { lock.unlock() }
        recvSet.insert(key)
        UserDefaults.standard.set(Array(recvSet), forKey: recvKey)
    }
}
