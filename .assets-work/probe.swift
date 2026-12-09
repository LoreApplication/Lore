// usage: probe <movie> [outdir scale t1 t2 ...]
// Prints duration, tracks, size, frame rate and bitrate; optionally saves frames at the
// given times (seconds) as PNGs, scaled by `scale`.
import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let args = CommandLine.arguments
let asset = AVURLAsset(url: URL(fileURLWithPath: args[1]))
let sem = DispatchSemaphore(value: 0)
Task {
    do {
        let dur = try await asset.load(.duration)
        print(String(format: "duration %.3f s", dur.seconds))
        for t in try await asset.load(.tracks) {
            let (size, fps, rate, range) = try await t.load(.naturalSize, .nominalFrameRate, .estimatedDataRate, .timeRange)
            let fmts = try await t.load(.formatDescriptions)
            var desc = ""
            for f in fmts {
                let st = CMFormatDescriptionGetMediaSubType(f)
                desc += String(format: "%c%c%c%c", (st >> 24) & 255, (st >> 16) & 255, (st >> 8) & 255, st & 255)
                if t.mediaType == .audio, let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(f)?.pointee {
                    desc += " \(asbd.mChannelsPerFrame)ch \(Int(asbd.mSampleRate))Hz"
                }
            }
            print("track \(t.mediaType.rawValue) \(desc) size \(Int(size.width))x\(Int(size.height)) fps \(fps) bitrate \(Int(rate)) start \(range.start.seconds) dur \(range.duration.seconds)")
        }
        if args.count > 3 {
            let out = args[2]
            let scale = Double(args[3])!
            let gen = AVAssetImageGenerator(asset: asset)
            gen.requestedTimeToleranceBefore = .zero
            gen.requestedTimeToleranceAfter = .zero
            for s in args[4...] {
                let t = Double(s)!
                let (img, actual) = try await gen.image(at: CMTime(seconds: t, preferredTimescale: 600))
                let w = Int(Double(img.width) * scale), h = Int(Double(img.height) * scale)
                let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
                ctx.interpolationQuality = .high
                ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
                let url = URL(fileURLWithPath: "\(out)/f_\(s).png")
                let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
                CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
                CGImageDestinationFinalize(dest)
                print("frame \(s) -> actual \(String(format: "%.3f", actual.seconds))")
            }
        }
    } catch {
        print("error: \(error)")
    }
    sem.signal()
}
sem.wait()
