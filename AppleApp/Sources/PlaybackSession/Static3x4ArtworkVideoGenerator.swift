#if os(iOS)
import AVFoundation
import CoreImage
import CryptoKit
import Foundation
import UIKit

/// Generates and caches a lightweight 1-second silent 3:4 H.264 MP4 from static
/// album artwork so iOS 26+ Lock Screen always renders full-screen 3:4 artwork.
enum Static3x4ArtworkVideoGenerator {
    struct Result: Sendable {
        let id: String
        let previewData: Data
        let videoURL: URL
    }

    private static let size = CGSize(width: 720, height: 960) // 3:4

    static func generate(from imageData: Data) async -> Result? {
        guard !imageData.isEmpty else { return nil }
        let digest = SHA256.hash(data: imageData).map { String(format: "%02x", $0) }.joined()
        let cacheDir = (FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory).appendingPathComponent("lockscreen-3x4", isDirectory: true)
        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)

        let mp4URL = cacheDir.appendingPathComponent("\(digest).mp4")
        let jpgURL = cacheDir.appendingPathComponent("\(digest).jpg")

        if FileManager.default.fileExists(atPath: mp4URL.path),
           let preview = try? Data(contentsOf: jpgURL), !preview.isEmpty {
            return Result(id: "static-3x4-\(digest)", previewData: preview, videoURL: mp4URL)
        }

        return await Task.detached(priority: .utility) {
            guard let source = UIImage(data: imageData),
                  let composite = render3x4Composite(from: source),
                  let previewData = composite.jpegData(compressionQuality: 0.85),
                  let cgImage = composite.cgImage else {
                return nil
            }
            try? previewData.write(to: jpgURL, options: .atomic)
            let ok = await writeSilentMP4(cgImage: cgImage, to: mp4URL)
            guard ok else { return nil }
            return Result(id: "static-3x4-\(digest)", previewData: previewData, videoURL: mp4URL)
        }.value
    }

    private static func render3x4Composite(from source: UIImage) -> UIImage? {
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { ctx in
            let rect = CGRect(origin: .zero, size: size)
            // Blurred extended background
            if let ciInput = CIImage(image: source),
               let filter = CIFilter(name: "CIGaussianBlur") {
                filter.setValue(ciInput, forKey: kCIInputImageKey)
                filter.setValue(36.0, forKey: kCIInputRadiusKey)
                let ciContext = CIContext(options: [.useSoftwareRenderer: false])
                if let output = filter.outputImage?.cropped(to: ciInput.extent),
                   let blurredCG = ciContext.createCGImage(output, from: ciInput.extent) {
                    UIImage(cgImage: blurredCG).draw(in: rect.insetBy(dx: -120, dy: 0))
                } else {
                    source.draw(in: rect.insetBy(dx: -120, dy: 0))
                }
            } else {
                source.draw(in: rect.insetBy(dx: -120, dy: 0))
            }
            UIColor.black.withAlphaComponent(0.24).setFill()
            ctx.fill(rect)

            // Centered crisp square cover
            let side: CGFloat = 580
            let artRect = CGRect(
                x: (size.width - side) / 2,
                y: (size.height - side) / 2 - 40,
                width: side,
                height: side
            )
            let clip = UIBezierPath(roundedRect: artRect, cornerRadius: 28)
            clip.addClip()
            source.draw(in: artRect)
        }
    }

    private static func writeSilentMP4(cgImage: CGImage, to url: URL) async -> Bool {
        try? FileManager.default.removeItem(at: url)
        guard let writer = try? AVAssetWriter(outputURL: url, fileType: .mp4) else { return false }
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(size.width),
            AVVideoHeightKey: Int(size.height)
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
                kCVPixelBufferWidthKey as String: Int(size.width),
                kCVPixelBufferHeightKey as String: Int(size.height)
            ]
        )
        guard writer.canAdd(input) else { return false }
        writer.add(input)
        guard writer.startWriting() else { return false }
        writer.startSession(atSourceTime: .zero)

        guard let buffer = pixelBuffer(from: cgImage) else {
            writer.cancelWriting()
            return false
        }

        while !input.isReadyForMoreMediaData {
            try? await Task.sleep(for: .milliseconds(5))
        }
        adaptor.append(buffer, withPresentationTime: .zero)

        while !input.isReadyForMoreMediaData {
            try? await Task.sleep(for: .milliseconds(5))
        }
        adaptor.append(buffer, withPresentationTime: CMTime(seconds: 1.0, preferredTimescale: 30))

        input.markAsFinished()
        await writer.finishWriting()
        return writer.status == .completed
    }

    private static func pixelBuffer(from cgImage: CGImage) -> CVPixelBuffer? {
        var pb: CVPixelBuffer?
        let attrs: [String: Any] = [
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
        ]
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault, Int(size.width), Int(size.height),
            kCVPixelFormatType_32ARGB, attrs as CFDictionary, &pb
        )
        guard status == kCVReturnSuccess, let buffer = pb else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let ctx = CGContext(
            data: CVPixelBufferGetBaseAddress(buffer),
            width: Int(size.width),
            height: Int(size.height),
            bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue
        ) else { return nil }
        ctx.draw(cgImage, in: CGRect(origin: .zero, size: size))
        return buffer
    }
}
#endif
