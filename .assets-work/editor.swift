// App Preview editor (AVFoundation; stands in for ffmpeg, which isn't installed).
// usage: editor <plan.json>
// The plan gives the source recording, the output size, the cut list (source time ranges
// played back to back, hard cuts, all moving forward in time) and full-frame RGBA overlay
// PNGs with their on-screen windows. Output: H.264 at 30 fps (~11 Mbps), plus a silent
// stereo AAC 256 kbps track.
import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import VideoToolbox

struct Segment: Decodable { let srcStart: Double; let srcEnd: Double }
struct Overlay: Decodable { let png: String; let start: Double; let end: Double; let fade: Double? }
struct Plan: Decodable {
    let source: String
    let output: String
    let width: Int
    let height: Int
    let mode: String            // "fill" (crop) or "fit" (pad with background)
    let background: [Double]    // RGB 0..1, used by "fit"
    let fps: Int
    let bitrate: Int
    let keyframeInterval: Int?
    let quality: Double?
    let segments: [Segment]
    let overlays: [Overlay]
}

func fail(_ s: String) -> Never { FileHandle.standardError.write((s + "\n").data(using: .utf8)!); exit(1) }

let planURL = URL(fileURLWithPath: CommandLine.arguments[1])
let plan = try! JSONDecoder().decode(Plan.self, from: Data(contentsOf: planURL))

func loadPNG(_ path: String) -> CGImage {
    guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
          let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { fail("can't read \(path)") }
    return img
}
let overlayImages = plan.overlays.map { loadPNG($0.png) }

// Reader
let asset = AVURLAsset(url: URL(fileURLWithPath: plan.source))
let sem = DispatchSemaphore(value: 0)
var vTrack: AVAssetTrack!
Task {
    vTrack = try! await asset.loadTracks(withMediaType: .video).first
    sem.signal()
}
sem.wait()
guard vTrack != nil else { fail("no video track") }
let reader = try! AVAssetReader(asset: asset)
let rOut = AVAssetReaderTrackOutput(track: vTrack, outputSettings: [
    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
])
rOut.alwaysCopiesSampleData = false
reader.add(rOut)
guard reader.startReading() else { fail("reader: \(String(describing: reader.error))") }

var current: (t: Double, img: CGImage)? = nil
var pending: CMSampleBuffer? = rOut.copyNextSampleBuffer()
func image(of sb: CMSampleBuffer) -> CGImage {
    guard let pb = CMSampleBufferGetImageBuffer(sb) else { fail("no image buffer") }
    var cg: CGImage?
    VTCreateCGImageFromCVPixelBuffer(pb, options: nil, imageOut: &cg)
    guard let cg else { fail("VTCreateCGImage failed") }
    return cg
}
/// The latest source frame at or before time t (times only move forward).
func frame(at t: Double) -> CGImage {
    while let sb = pending, CMSampleBufferGetPresentationTimeStamp(sb).seconds <= t + 1e-4 {
        current = (CMSampleBufferGetPresentationTimeStamp(sb).seconds, image(of: sb))
        pending = rOut.copyNextSampleBuffer()
    }
    if current == nil, let sb = pending {   // t before the first frame
        current = (CMSampleBufferGetPresentationTimeStamp(sb).seconds, image(of: sb))
        pending = rOut.copyNextSampleBuffer()
    }
    guard let c = current else { fail("no frames") }
    return c.img
}

// Writer
let outURL = URL(fileURLWithPath: plan.output)
try? FileManager.default.removeItem(at: outURL)
let fileType: AVFileType = plan.output.hasSuffix(".mov") ? .mov : .mp4
let writer = try! AVAssetWriter(outputURL: outURL, fileType: fileType)
let vIn = AVAssetWriterInput(mediaType: .video, outputSettings: [
    AVVideoCodecKey: AVVideoCodecType.h264,
    AVVideoWidthKey: plan.width,
    AVVideoHeightKey: plan.height,
    AVVideoCompressionPropertiesKey: [
        AVVideoAverageBitRateKey: plan.bitrate,
        AVVideoExpectedSourceFrameRateKey: plan.fps,
        // Static UI compresses to ~2.5 Mbps with 1 s GOPs; short GOPs bring the average up
        // toward the App Preview 10–12 Mbps target. (Quality key is unsupported for avc1 here.)
        AVVideoMaxKeyFrameIntervalKey: plan.keyframeInterval ?? plan.fps,
        AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
        AVVideoH264EntropyModeKey: AVVideoH264EntropyModeCABAC,
    ],
    AVVideoColorPropertiesKey: [
        AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
        AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
    ],
])
vIn.expectsMediaDataInRealTime = false
let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: vIn, sourcePixelBufferAttributes: [
    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
    kCVPixelBufferWidthKey as String: plan.width,
    kCVPixelBufferHeightKey as String: plan.height,
])
writer.add(vIn)

let sampleRate = 48000.0
var acl = AudioChannelLayout()
acl.mChannelLayoutTag = kAudioChannelLayoutTag_Stereo
let aIn = AVAssetWriterInput(mediaType: .audio, outputSettings: [
    AVFormatIDKey: kAudioFormatMPEG4AAC,
    AVNumberOfChannelsKey: 2,
    AVSampleRateKey: sampleRate,
    AVEncoderBitRateKey: 256_000,
    AVChannelLayoutKey: Data(bytes: &acl, count: MemoryLayout<AudioChannelLayout>.size),
])
aIn.expectsMediaDataInRealTime = false
writer.add(aIn)

guard writer.startWriting() else { fail("writer: \(String(describing: writer.error))") }
writer.startSession(atSourceTime: .zero)

// Output timeline
var bounds: [(outStart: Double, seg: Segment)] = []
var acc = 0.0
for s in plan.segments { bounds.append((acc, s)); acc += s.srcEnd - s.srcStart }
let total = acc
let nFrames = Int((total * Double(plan.fps)).rounded())
print("timeline \(total)s, \(nFrames) frames"); fflush(stdout)

func sourceTime(_ t: Double) -> Double {
    var b = bounds[0]
    for x in bounds where x.outStart <= t + 1e-9 { b = x }
    return b.seg.srcStart + (t - b.outStart)
}

// Silent stereo audio (float32 PCM, encoded to AAC by the writer). It is appended in step
// with the video: AVAssetWriter interleaves, so feeding one input alone stalls the other.
var asbd = AudioStreamBasicDescription(mSampleRate: sampleRate, mFormatID: kAudioFormatLinearPCM,
    mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked, mBytesPerPacket: 8, mFramesPerPacket: 1,
    mBytesPerFrame: 8, mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0)
var fmt: CMAudioFormatDescription?
CMAudioFormatDescriptionCreate(allocator: nil, asbd: &asbd, layoutSize: 0, layout: nil, magicCookieSize: 0,
                               magicCookie: nil, extensions: nil, formatDescriptionOut: &fmt)
let totalSamples = Int(total * sampleRate)
var written = 0
func appendAudio(upTo seconds: Double) {
    let target = min(totalSamples, Int(seconds * sampleRate))
    while written < target && aIn.isReadyForMoreMediaData {
        let n = min(4800, target - written)
        var block: CMBlockBuffer?
        CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: n * 8, blockAllocator: nil,
                                           customBlockSource: nil, offsetToData: 0, dataLength: n * 8, flags: 0,
                                           blockBufferOut: &block)
        CMBlockBufferFillDataBytes(with: 0, blockBuffer: block!, offsetIntoDestination: 0, dataLength: n * 8)
        var sb: CMSampleBuffer?
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: block!, formatDescription: fmt!,
            sampleCount: n, presentationTimeStamp: CMTime(value: CMTimeValue(written), timescale: CMTimeScale(sampleRate)),
            packetDescriptions: nil, sampleBufferOut: &sb)
        aIn.append(sb!)
        written += n
    }
}

let W = plan.width, H = plan.height
let cs = CGColorSpace(name: CGColorSpace.sRGB)!
func render(_ i: Int) -> CVPixelBuffer {
    let t = Double(i) / Double(plan.fps)
    let src = frame(at: sourceTime(t))
    var pbOut: CVPixelBuffer?
    CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pbOut)
    guard let pb = pbOut else { fail("no pixel buffer") }
    CVPixelBufferLockBaseAddress(pb, [])
    let ctx = CGContext(data: CVPixelBufferGetBaseAddress(pb), width: W, height: H, bitsPerComponent: 8,
                        bytesPerRow: CVPixelBufferGetBytesPerRow(pb), space: cs,
                        bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    ctx.interpolationQuality = .high
    let bg = plan.background
    ctx.setFillColor(red: bg[0], green: bg[1], blue: bg[2], alpha: 1)
    ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
    let sw = Double(src.width), sh = Double(src.height)
    let scale = plan.mode == "fill" ? max(Double(W) / sw, Double(H) / sh) : min(Double(W) / sw, Double(H) / sh)
    let dw = sw * scale, dh = sh * scale
    ctx.draw(src, in: CGRect(x: (Double(W) - dw) / 2, y: (Double(H) - dh) / 2, width: dw, height: dh))
    for (k, o) in plan.overlays.enumerated() where t >= o.start && t < o.end {
        let f = o.fade ?? 0.2
        var a = 1.0
        if f > 0 { a = min(1, (t - o.start) / f, (o.end - t) / f) }
        ctx.saveGState()
        ctx.setAlpha(max(0, a))
        ctx.draw(overlayImages[k], in: CGRect(x: 0, y: 0, width: W, height: H))
        ctx.restoreGState()
    }
    CVPixelBufferUnlockBaseAddress(pb, [])
    return pb
}

// Each input pulls its own data when the writer is ready for it (no interleave deadlock).
let group = DispatchGroup()
group.enter()
group.enter()
var next = 0
vIn.requestMediaDataWhenReady(on: DispatchQueue(label: "video")) {
    while vIn.isReadyForMoreMediaData {
        if next >= nFrames {
            vIn.markAsFinished()
            reader.cancelReading()
            group.leave()
            return
        }
        adaptor.append(render(next), withPresentationTime: CMTime(value: CMTimeValue(next), timescale: CMTimeScale(plan.fps)))
        if next % 90 == 0 { print("frame \(next)/\(nFrames)"); fflush(stdout) }
        next += 1
    }
}
var audioDone = false
aIn.requestMediaDataWhenReady(on: DispatchQueue(label: "audio")) {
    while aIn.isReadyForMoreMediaData && !audioDone {
        if written >= totalSamples {
            aIn.markAsFinished()
            audioDone = true
            group.leave()
            return
        }
        appendAudio(upTo: Double(written + 4800) / sampleRate)
    }
}
group.wait()

writer.endSession(atSourceTime: CMTime(value: CMTimeValue(nFrames), timescale: CMTimeScale(plan.fps)))
let done = DispatchSemaphore(value: 0)
writer.finishWriting { done.signal() }
done.wait()
if writer.status != .completed { fail("write failed: \(String(describing: writer.error))") }
print("wrote \(plan.output)")
