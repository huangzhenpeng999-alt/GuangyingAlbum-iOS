import Foundation
import Photos
import UIKit
import UniformTypeIdentifiers

final class PhotoManager: ObservableObject {
    @Published var items: [MediaAssetItem] = []

    func requestAndLoad(forDevice deviceName: String?) {
        PHPhotoLibrary.requestAuthorization(for: .readWrite) { status in
            guard status == .authorized || status == .limited else { return }
            self.loadAssets(forDevice: deviceName)
        }
    }

    func loadAssets(forDevice deviceName: String?) {
        let records = TransferStore.shared.getRecords(for: deviceName)
        let opts = PHFetchOptions()
        opts.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        let fetchResult = PHAsset.fetchAssets(with: opts)

        var loaded: [MediaAssetItem] = []
        fetchResult.enumerateObjects { asset, _, _ in
            let resources = PHAssetResource.assetResources(for: asset)
            for res in resources {
                // 导出原图和实况视频（包括 pairedVideo）
                if res.type == .photo || res.type == .video || res.type == .pairedVideo || res.type == .fullSizePhoto || res.type == .fullSizeVideo {
                    let size = (res.value(forKey: "fileSize") as? Int64) ?? 0
                    if size <= 0 { continue }
                    let isVid = (res.type == .video || res.type == .pairedVideo || res.type == .fullSizeVideo)
                    let name = res.originalFilename
                    let mime = Self.mimeType(for: res.uniformTypeIdentifier, isVideo: isVid)
                    let dateMs = Int64((asset.creationDate?.timeIntervalSince1970 ?? Date().timeIntervalSince1970) * 1000)

                    var item = MediaAssetItem(
                        id: asset.localIdentifier,
                        asset: asset,
                        resource: res,
                        displayName: name,
                        mimeType: mime,
                        size: size,
                        dateTakenMs: dateMs,
                        isVideo: isVid
                    )
                    if let rec = records[item.transferKey] {
                        item.status = rec.status
                        item.transferredBytes = rec.transferredBytes
                    }
                    loaded.append(item)
                }
            }
        }
        DispatchQueue.main.async {
            self.items = loaded
        }
    }

    static func mimeType(for uti: String, isVideo: Bool) -> String {
        if let utType = UTType(uti), let mime = utType.preferredMIMEType {
            return mime
        }
        return isVideo ? "video/mp4" : "image/jpeg"
    }

    static func saveReceivedFileToPhotos(fileURL: URL, isVideo: Bool, completion: @escaping (Bool) -> Void) {
        PHPhotoLibrary.shared().performChanges({
            if isVideo {
                PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: fileURL)
            } else {
                PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: fileURL)
            }
        }) { success, _ in
            completion(success)
        }
    }
}
