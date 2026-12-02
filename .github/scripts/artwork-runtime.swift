import AVFoundation
import CoreGraphics
import CryptoKit
import Foundation

@main
struct ArtworkRuntimeValidation {
    @MainActor
    static func main() async throws {
        guard let source = ProcessInfo.processInfo.environment["ARTWORK_VIDEO_URL"],
              let videoURL = URL(string: source),
              CommandLine.arguments.count == 3 else {
            fatalError("A real artwork video URL, cover image, and report destination are required")
        }
        let data = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
        let request = AnimatedArtworkRequest(id: UUID(), data: data, videoURL: videoURL)
        let started = Date()
        guard let output = await request.fileURL() else {
            let report = try await AnimatedArtworkDiagnostics.shared.export()
            print(try String(contentsOf: report, encoding: .utf8))
            fatalError("The artwork request failed")
        }
        let asset = AVURLAsset(url: output)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            fatalError("The result has no video track")
        }
        let size = try await track.load(.naturalSize)
        let duration = try await asset.load(.duration)
        let earlyReport = try await AnimatedArtworkDiagnostics.shared.export()
        let earlyText = try String(contentsOf: earlyReport, encoding: .utf8)
        try earlyText.write(toFile: CommandLine.arguments[2], atomically: true, encoding: .utf8)
        FileHandle.standardOutput.write(Data("Output: \(size), duration=\(duration.seconds)\n\(earlyText)\n".utf8))
        precondition(size == CGSize(width: 1_440, height: 1_920))
        precondition(abs(duration.seconds - 4) < 0.1)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 96, height: 128)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let first = try await generator.image(at: .zero).image
        let later = try await generator.image(at: CMTime(seconds: 1, preferredTimescale: 600)).image
        let firstDigest = try digest(first)
        let laterDigest = try digest(later)
        precondition(firstDigest != laterDigest, "The result must retain moving frames")
        print("Dynamic artwork: 1440x1920, \(duration.seconds) seconds, distinct decoded frames; \(Date().timeIntervalSince(started)) seconds to prepare")

        let still = AnimatedArtworkRequest(id: UUID(), data: data, videoURL: nil)
        guard let stillURL = await still.fileURL() else {
            fatalError("The still artwork request failed")
        }
        let stillAsset = AVURLAsset(url: stillURL)
        let stillTracks = try await stillAsset.loadTracks(withMediaType: .video)
        let stillSize = try await stillTracks[0].load(.naturalSize)
        precondition(stillSize == CGSize(width: 1_440, height: 1_920))
        let stillGenerator = AVAssetImageGenerator(asset: stillAsset)
        _ = try await stillGenerator.image(at: .zero)
        print("Still artwork: 1440x1920, decodable frame")

        let report = try await AnimatedArtworkDiagnostics.shared.export()
        let text = try String(contentsOf: report, encoding: .utf8)
        precondition(text.contains("dynamic conversion complete"))
        precondition(!text.contains(source))
        try text.write(toFile: CommandLine.arguments[2], atomically: true, encoding: .utf8)
        print(text)
    }

    static func digest(_ image: CGImage) throws -> SHA256.Digest {
        var pixels = Data(count: image.width * image.height * 4)
        try pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: image.width,
                height: image.height,
                bitsPerComponent: 8,
                bytesPerRow: image.width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { throw URLError(.cannotDecodeContentData) }
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return SHA256.hash(data: pixels)
    }
}
