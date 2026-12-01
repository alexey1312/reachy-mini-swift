import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// A personality's avatar when this device has one, and its monogram otherwise.
///
/// The avatar is a sticker on a transparent background, with a margin round the
/// head, so it sits on the monogram's own tinted disc and is clipped to it.
struct PersonaAvatarDisc: View {
    let png: Data?
    let name: String
    var size: CGFloat = 32

    var body: some View {
        if let image = png.flatMap(Self.decode) {
            Circle()
                .fill(.tint.opacity(0.2))
                .overlay {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                }
                .clipShape(Circle())
                .frame(width: size, height: size)
        } else {
            MonogramDisc(text: name, size: size)
        }
    }

    /// Decoded per draw. The record is a 256 px PNG, a row draws it seldom, and a
    /// cache here would be a second copy of what the list model already holds.
    static func decode(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }
}

#if DEBUG
    extension PersonaAvatarDisc {
        /// A sticker drawn in code — a white head with two eyes, two antennas and a
        /// chef's hat on a transparent background — so a preview shows an avatar
        /// without a bundled file or a call to the Space.
        static let previewPNG: Data = {
            let side = 256
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(
                      data: nil,
                      width: side,
                      height: side,
                      bitsPerComponent: 8,
                      bytesPerRow: 0,
                      space: space,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  )
            else { return Data() }
            // Core Graphics counts up from the bottom.
            context.setLineCap(.round)
            context.setLineWidth(6)
            context.setStrokeColor(CGColor(gray: 0.15, alpha: 1))
            context.strokeLineSegments(between: [
                CGPoint(x: 100, y: 170), CGPoint(x: 78, y: 226),
                CGPoint(x: 156, y: 170), CGPoint(x: 178, y: 226),
            ])
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fillEllipse(in: CGRect(x: 52, y: 40, width: 152, height: 140))
            context.setLineWidth(4)
            context.strokeEllipse(in: CGRect(x: 52, y: 40, width: 152, height: 140))
            context.setFillColor(CGColor(gray: 0.1, alpha: 1))
            context.fill(CGRect(x: 96, y: 104, width: 64, height: 10))
            context.fillEllipse(in: CGRect(x: 80, y: 92, width: 34, height: 34))
            context.fillEllipse(in: CGRect(x: 142, y: 92, width: 34, height: 34))
            context.setFillColor(CGColor(red: 0.98, green: 0.97, blue: 0.93, alpha: 1))
            context.fillEllipse(in: CGRect(x: 84, y: 160, width: 88, height: 60))
            context.strokeEllipse(in: CGRect(x: 84, y: 160, width: 88, height: 60))
            guard let image = context.makeImage() else { return Data() }
            let output = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(
                output as CFMutableData,
                UTType.png.identifier as CFString,
                1,
                nil
            ) else { return Data() }
            CGImageDestinationAddImage(destination, image, nil)
            CGImageDestinationFinalize(destination)
            return output as Data
        }()
    }
#endif
