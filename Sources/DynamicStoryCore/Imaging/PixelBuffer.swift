import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum ImagingError: Error, LocalizedError, Sendable {
    case failedToLoadImage(URL)
    case failedToCreateContext(Int, Int)
    case failedToCreateImage
    case failedToEncodePNG
    case dimensionMismatch(expected: (Int, Int), actual: (Int, Int), frameID: String)

    public var errorDescription: String? {
        switch self {
        case .failedToLoadImage(let url):
            return "Failed to load image at \(url.path)."
        case .failedToCreateContext(let w, let h):
            return "Failed to create \(w)x\(h) sRGB bitmap context."
        case .failedToCreateImage:
            return "Failed to create CGImage from pixel buffer."
        case .failedToEncodePNG:
            return "Failed to encode CGImage as PNG data."
        case .dimensionMismatch(let expected, let actual, let frameID):
            return "Frame '\(frameID)' has size \(actual.0)x\(actual.1), expected \(expected.0)x\(expected.1)."
        }
    }
}

/// 8-bit sRGB RGBA pixel buffer.
public struct PixelBuffer: Sendable {
    public let width: Int
    public let height: Int
    public let rgba: [UInt8]

    public init(width: Int, height: Int, rgba: [UInt8]) {
        self.width = width
        self.height = height
        self.rgba = rgba
    }
}

public enum ImageCodec {
    public static let srgbColorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

    public static func loadCGImage(at url: URL) throws -> CGImage {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            throw ImagingError.failedToLoadImage(url)
        }
        return cgImage
    }

    public static func decodeToPixelBuffer(_ cgImage: CGImage) throws -> PixelBuffer {
        let w = cgImage.width
        let h = cgImage.height
        var rgba = [UInt8](repeating: 0, count: w * h * 4)
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let ctx = CGContext(
            data: &rgba,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: srgbColorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            throw ImagingError.failedToCreateContext(w, h)
        }
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))
        return PixelBuffer(width: w, height: h, rgba: rgba)
    }

    public static func loadPixelBuffer(at url: URL) throws -> (CGImage, PixelBuffer) {
        let img = try loadCGImage(at: url)
        let buf = try decodeToPixelBuffer(img)
        return (img, buf)
    }

    public static func makeCGImage(from buffer: PixelBuffer) throws -> CGImage {
        let data = Data(buffer.rgba)
        guard let provider = CGDataProvider(data: data as CFData) else {
            throw ImagingError.failedToCreateImage
        }
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
        guard let img = CGImage(
            width: buffer.width,
            height: buffer.height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: buffer.width * 4,
            space: srgbColorSpace,
            bitmapInfo: bitmapInfo,
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        ) else {
            throw ImagingError.failedToCreateImage
        }
        return img
    }

    public static func encodePNG(_ image: CGImage) throws -> Data {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(
            data as CFMutableData,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            throw ImagingError.failedToEncodePNG
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else {
            throw ImagingError.failedToEncodePNG
        }
        return data as Data
    }

    public static func writePNG(_ image: CGImage, to url: URL) throws {
        let data = try encodePNG(image)
        try data.write(to: url, options: .atomic)
    }

    /// Cancels measured offset `(dx, dy)` with a rigid translation. Extend the last valid
    /// pixels into the exposed border to preserve the original dimensions and interior scale.
    public static func shiftAndRestoreSize(
        _ image: CGImage,
        offsetX dx: Double,
        offsetY dy: Double
    ) throws -> CGImage {
        let w = image.width
        let h = image.height
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue

        guard let ctx = CGContext(
            data: nil,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: srgbColorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            throw ImagingError.failedToCreateContext(w, h)
        }

        let width = Double(w)
        let height = Double(h)
        guard abs(dx) < width, abs(dy) < height else { throw ImagingError.failedToCreateImage }
        ctx.interpolationQuality = dx == dx.rounded() && dy == dy.rounded() ? .none : .high
        // Canvas Y points up and crop coordinates are measured from the image's top left.
        ctx.draw(image, in: CGRect(x: -dx, y: dy, width: width, height: height))

        func extend(_ source: CGRect, into border: CGRect) throws {
            guard let edge = image.cropping(to: source) else { throw ImagingError.failedToCreateImage }
            ctx.draw(edge, in: border)
        }

        let sourceX = dx < 0 ? 0 : width - 1
        let sourceY = dy < 0 ? 0 : height - 1
        let borderX = dx < 0 ? 0 : width - dx
        let borderY = dy < 0 ? height + dy : 0
        if dx != 0 {
            try extend(
                CGRect(x: sourceX, y: 0, width: 1, height: height),
                into: CGRect(x: borderX, y: dy, width: abs(dx), height: height)
            )
        }
        if dy != 0 {
            try extend(
                CGRect(x: 0, y: sourceY, width: width, height: 1),
                into: CGRect(x: -dx, y: borderY, width: width, height: abs(dy))
            )
        }
        if dx != 0 && dy != 0 {
            try extend(
                CGRect(x: sourceX, y: sourceY, width: 1, height: 1),
                into: CGRect(x: borderX, y: borderY, width: abs(dx), height: abs(dy))
            )
        }

        guard let out = ctx.makeImage() else {
            throw ImagingError.failedToCreateImage
        }
        return out
    }
}
