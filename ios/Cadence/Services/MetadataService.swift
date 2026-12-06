import AVFoundation
import CoreAudio
import CoreImage
import CoreMedia
import Foundation
import UIKit

public struct ExtractedTrackMetadata: Sendable {
    public let title: String
    public let artist: String
    public let album: String
    public let durationSeconds: Double
    public let formatExt: String
    public let isLossless: Bool
    public let sampleRateHz: Int?
    public let bitDepth: Int?
    public let artworkData: Data?
    public let primaryHex: String
    public let secondaryHex: String
}

public enum MetadataService {
    private static let losslessExtensions: Set<String> = ["flac", "alac", "wav", "aiff", "aif"]

    public static func extract(from fileURL: URL) async -> ExtractedTrackMetadata {
        let asset = AVURLAsset(url: fileURL)
        let ext = fileURL.pathExtension.lowercased()
        let fallbackTitle = fileURL.deletingPathExtension().lastPathComponent

        var title = fallbackTitle
        var artist = "Unknown Artist"
        var album = ""
        var artworkData: Data?

        if let metadata = try? await asset.load(.commonMetadata) {
            for item in metadata {
                switch item.commonKey {
                case .commonKeyTitle:
                    if let val = try? await item.load(.stringValue), !val.isEmpty { title = val }
                case .commonKeyArtist:
                    if let val = try? await item.load(.stringValue), !val.isEmpty { artist = val }
                case .commonKeyAlbumName:
                    if let val = try? await item.load(.stringValue), !val.isEmpty { album = val }
                case .commonKeyArtwork:
                    if artworkData == nil, let data = try? await item.load(.dataValue) {
                        artworkData = data
                    }
                default:
                    break
                }
            }
        }

        // Split "Artist - Title" filename if tags were absent
        if artist == "Unknown Artist", title.contains(" - ") {
            let parts = title.components(separatedBy: " - ")
            if parts.count >= 2 {
                artist = parts[0].trimmingCharacters(in: .whitespaces)
                title = parts.dropFirst().joined(separator: " - ").trimmingCharacters(in: .whitespaces)
            }
        }

        let durationCM = (try? await asset.load(.duration)) ?? .zero
        let durationSeconds = max(0, CMTimeGetSeconds(durationCM).isFinite ? CMTimeGetSeconds(durationCM) : 0)

        var sampleRateHz: Int?
        var bitDepth: Int?
        var isLossless = losslessExtensions.contains(ext)

        if let audioTrack = (try? await asset.loadTracks(withMediaType: .audio))?.first,
           let formatDescs = try? await audioTrack.load(.formatDescriptions) {
            for desc in formatDescs {
                let formatID = CMFormatDescriptionGetMediaSubType(desc)
                if formatID == kAudioFormatFLAC || formatID == kAudioFormatAppleLossless || formatID == kAudioFormatLinearPCM {
                    isLossless = true
                }
                if let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(desc)?.pointee {
                    if asbd.mSampleRate > 0 {
                        sampleRateHz = Int(asbd.mSampleRate.rounded())
                    }
                    if asbd.mBitsPerChannel > 0 {
                        bitDepth = Int(asbd.mBitsPerChannel)
                    }
                }
            }
        }

        // Fallback to pure Swift FLAC STREAMINFO parser if CoreAudio left bit depth nil
        if ext == "flac", (sampleRateHz == nil || bitDepth == nil) {
            if let flac = parseFLACStreamInfo(fileURL) {
                sampleRateHz = sampleRateHz ?? flac.sampleRate
                bitDepth = bitDepth ?? flac.bitDepth
            }
        }

        let palette = extractPaletteHexes(from: artworkData)

        return ExtractedTrackMetadata(
            title: title,
            artist: artist,
            album: album,
            durationSeconds: durationSeconds,
            formatExt: ext.isEmpty ? "audio" : ext,
            isLossless: isLossless,
            sampleRateHz: sampleRateHz,
            bitDepth: bitDepth,
            artworkData: artworkData,
            primaryHex: palette.primary,
            secondaryHex: palette.secondary
        )
    }

    public static func extractPaletteHexes(from imageData: Data?) -> (primary: String, secondary: String) {
        guard let imageData,
              let uiImage = UIImage(data: imageData),
              let ciImage = CIImage(image: uiImage) else {
            return ("#C8479E", "#3D5FE8")
        }

        let extent = ciImage.extent
        guard !extent.isEmpty else { return ("#C8479E", "#3D5FE8") }

        let topHalf = CGRect(x: extent.minX, y: extent.midY, width: extent.width, height: extent.height / 2)
        let bottomHalf = CGRect(x: extent.minX, y: extent.minY, width: extent.width, height: extent.height / 2)

        let c1 = averageColor(ciImage: ciImage, rect: topHalf) ?? UIColor(red: 0.78, green: 0.28, blue: 0.62, alpha: 1)
        let c2 = averageColor(ciImage: ciImage, rect: bottomHalf) ?? UIColor(red: 0.24, green: 0.37, blue: 0.91, alpha: 1)

        return (vibrantHex(c1, fallback: "#C8479E"), vibrantHex(c2, fallback: "#3D5FE8"))
    }

    private static func averageColor(ciImage: CIImage, rect: CGRect) -> UIColor? {
        guard let filter = CIFilter(name: "CIAreaAverage", parameters: [
            kCIInputImageKey: ciImage,
            kCIInputExtentKey: CIVector(cgRect: rect)
        ]),
        let output = filter.outputImage else { return nil }

        var bitmap = [UInt8](repeating: 0, count: 4)
        let context = CIContext(options: [.workingColorSpace: kCFNull as Any])
        context.render(
            output,
            toBitmap: &bitmap,
            rowBytes: 4,
            bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
            format: .RGBA8,
            colorSpace: nil
        )
        return UIColor(
            red: CGFloat(bitmap[0]) / 255.0,
            green: CGFloat(bitmap[1]) / 255.0,
            blue: CGFloat(bitmap[2]) / 255.0,
            alpha: 1.0
        )
    }

    private static func vibrantHex(_ color: UIColor, fallback: String) -> String {
        var h: CGFloat = 0
        var s: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        guard color.getHue(&h, saturation: &s, brightness: &b, alpha: &a) else {
            return fallback
        }
        // Keep ambient mesh luminous & rich even on dark or muted album covers
        let tunedS = max(s, 0.48)
        let tunedB = min(max(b, 0.42), 0.88)
        let tuned = UIColor(hue: h, saturation: tunedS, brightness: tunedB, alpha: 1.0)
        var r: CGFloat = 0, g: CGFloat = 0, bl: CGFloat = 0
        tuned.getRed(&r, green: &g, blue: &bl, alpha: &a)
        return String(format: "#%02X%02X%02X", Int(r * 255), Int(g * 255), Int(bl * 255))
    }

    private static func parseFLACStreamInfo(_ url: URL) -> (sampleRate: Int, bitDepth: Int)? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 42), data.count >= 42 else { return nil }
        guard data[0] == 0x66, data[1] == 0x4C, data[2] == 0x61, data[3] == 0x43 else { return nil } // "fLaC"
        let blockType = data[4] & 0x7F
        guard blockType == 0 else { return nil }
        // STREAMINFO bytes 18..25 inside file (streaminfo offset 8 + 10 = 18)
        var packed: UInt64 = 0
        for idx in 18..<26 {
            packed = (packed << 8) | UInt64(data[idx])
        }
        let sampleRate = Int((packed >> 44) & 0xFFFFF)
        let bitDepth = Int(((packed >> 36) & 0x1F) + 1)
        return (sampleRate, bitDepth)
    }
}
