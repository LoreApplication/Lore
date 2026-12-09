// usage: pts <movie>  — prints every video sample's presentation time (no decoding).
import AVFoundation
import Foundation

let asset = AVURLAsset(url: URL(fileURLWithPath: CommandLine.arguments[1]))
let sem = DispatchSemaphore(value: 0)
Task {
    let track = try! await asset.loadTracks(withMediaType: .video).first!
    let reader = try! AVAssetReader(asset: asset)
    let out = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
    reader.add(out)
    reader.startReading()
    var line: [String] = []
    while let sb = out.copyNextSampleBuffer() {
        let t = CMSampleBufferGetPresentationTimeStamp(sb).seconds
        if t.isFinite { line.append(String(format: "%.2f", t)) }
    }
    print(line.count, "frames")
    print(line.joined(separator: " "))
    sem.signal()
}
sem.wait()
