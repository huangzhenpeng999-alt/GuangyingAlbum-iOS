import Foundation
import Photos

enum TransferStatus: Int, Codable {
    case unsent = 0
    case partial = 1
    case sent = 2
}

struct MediaAssetItem: Identifiable {
    let id: String
    let asset: PHAsset
    let resource: PHAssetResource
    let displayName: String
    let mimeType: String
    let size: Int64
    let dateTakenMs: Int64
    let isVideo: Bool
    var status: TransferStatus = .unsent
    var transferredBytes: Int64 = 0
    var isSelected: Bool = false

    var transferKey: String {
        let safeId = id.replacingOccurrences(of: "/", with: "_")
        return "\(safeId)_\(displayName)_\(size)"
    }

    var progressPercent: Int {
        guard size > 0 else { return 0 }
        return Int(min(100, max(0, (transferredBytes * 100) / size)))
    }

    var formatLabel: String {
        let ext = (displayName as NSString).pathExtension.uppercased()
        if !ext.isEmpty {
            return isVideo ? "▶ \(ext)" : ext
        }
        return isVideo ? "▶ MOV" : "JPG"
    }
}

struct PeerDevice: Identifiable, Hashable {
    var id: String { "\(host):\(port)" }
    let name: String
    let host: String
    let port: UInt16
}
