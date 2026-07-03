import Foundation
import Photos
import UIKit

struct PhotoLibrary {
    static func requestAccess() async -> Bool {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        return status == .authorized || status == .limited
    }

    static func photos(from start: Date, to end: Date, limit: Int = 30) async -> [UIImage] {
        guard await requestAccess() else { return [] }
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "creationDate >= %@ AND creationDate <= %@",
                                        start as NSDate, end as NSDate)
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.fetchLimit = limit
        let fetch = PHAsset.fetchAssets(with: .image, options: options)
        var assets: [PHAsset] = []
        fetch.enumerateObjects { asset, _, _ in assets.append(asset) }
        let manager = PHImageManager.default()
        let req = PHImageRequestOptions()
        req.isSynchronous = false
        req.deliveryMode = .highQualityFormat
        req.isNetworkAccessAllowed = true
        let target = CGSize(width: 1200, height: 1200)
        var images: [UIImage] = []
        await withTaskGroup(of: UIImage?.self) { group in
            for asset in assets {
                group.addTask {
                    await withCheckedContinuation { (cont: CheckedContinuation<UIImage?, Never>) in
                        manager.requestImage(for: asset, targetSize: target,
                                             contentMode: .aspectFit, options: req) { img, _ in
                            cont.resume(returning: img)
                        }
                    }
                }
            }
            for await img in group { if let img = img { images.append(img) } }
        }
        return images
    }
}
