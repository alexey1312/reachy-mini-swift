import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Makes the Space's image small enough to keep beside a personality.
///
/// The Space draws 2048 × 2048 RGBA, about 5 MB. A row shows the avatar at 32 pt
/// and the editor at 64 pt, which is 192 px at 3×, so 256 px is enough for both
/// and keeps a record in the tens of kilobytes. ImageIO decodes the original at the
/// reduced size directly, so the full-size bitmap never sits in memory.
public enum PersonaAvatarImage {
    public static let pixelSize = 256

    /// A PNG of at most `maxPixelSize` on its longer side, with its transparency
    /// kept, or nil when the data is not an image ImageIO can read.
    public static func thumbnail(of data: Data, maxPixelSize: Int = pixelSize) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0
        else { return nil }
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ] as CFDictionary
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output as CFMutableData,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }
}
