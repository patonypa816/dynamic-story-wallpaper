#!/usr/bin/env swift
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

// MARK: - Config

let home = FileManager.default.homeDirectoryForCurrentUser.path
let inputDir = "\(home)/Pictures/DynamicWallpapers/sources_5k"
let outputDir = "\(home)/Pictures/DynamicWallpapers"
let outputPath = "\(outputDir)/五行晨昼暮夜_5K.heic"
let previewDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : nil

let sourceFiles = ["晨_5k.png", "昼_5k.png", "暮_5k.png", "夜_5k.png"] // 0: 晨, 1: 昼, 2: 暮, 3: 夜

struct FrameSpec {
    let label: String
    let hour: Double
    let fromIdx: Int
    let toIdx: Int
    let weight: Double
}

// 24 distinct 5K frames:
// - Night (夜): 20:00 ~ 08:00 (pure 夜, mapped at both 00:00 and 20:00)
// - Morning / Day / Evening symmetrically distributed across 08:00 ~ 20:00 every 30 min
// Frame 0 is pure 昼 (13:30) as cover thumbnail & Light Mode static frame.
let frameSpecs: [FrameSpec] = [
    // Frame 0: Pure Day (cover + Light Mode static frame)
    FrameSpec(label: "13:30 昼100%",        hour: 13.5, fromIdx: 1, toIdx: 1, weight: 0.00),

    // Night -> Morning (08:00 ~ 09:30)
    FrameSpec(label: "08:00 夜85%→晨15%",   hour:  8.0, fromIdx: 3, toIdx: 0, weight: 0.15),
    FrameSpec(label: "08:30 夜62%→晨38%",   hour:  8.5, fromIdx: 3, toIdx: 0, weight: 0.38),
    FrameSpec(label: "09:00 夜35%→晨65%",   hour:  9.0, fromIdx: 3, toIdx: 0, weight: 0.65),
    FrameSpec(label: "09:30 夜12%→晨88%",   hour:  9.5, fromIdx: 3, toIdx: 0, weight: 0.88),

    // Pure Morning
    FrameSpec(label: "10:00 晨100%",        hour: 10.0, fromIdx: 0, toIdx: 0, weight: 0.00),

    // Morning -> Day (10:30 ~ 13:00)
    FrameSpec(label: "10:30 晨90%→昼10%",   hour: 10.5, fromIdx: 0, toIdx: 1, weight: 0.10),
    FrameSpec(label: "11:00 晨76%→昼24%",   hour: 11.0, fromIdx: 0, toIdx: 1, weight: 0.24),
    FrameSpec(label: "11:30 晨58%→昼42%",   hour: 11.5, fromIdx: 0, toIdx: 1, weight: 0.42),
    FrameSpec(label: "12:00 晨40%→昼60%",   hour: 12.0, fromIdx: 0, toIdx: 1, weight: 0.60),
    FrameSpec(label: "12:30 晨22%→昼78%",   hour: 12.5, fromIdx: 0, toIdx: 1, weight: 0.78),
    FrameSpec(label: "13:00 晨09%→昼91%",   hour: 13.0, fromIdx: 0, toIdx: 1, weight: 0.91),

    // Day -> Evening (14:30 ~ 17:00)
    FrameSpec(label: "14:30 昼91%→暮09%",   hour: 14.5, fromIdx: 1, toIdx: 2, weight: 0.09),
    FrameSpec(label: "15:00 昼78%→暮22%",   hour: 15.0, fromIdx: 1, toIdx: 2, weight: 0.22),
    FrameSpec(label: "15:30 昼60%→暮40%",   hour: 15.5, fromIdx: 1, toIdx: 2, weight: 0.40),
    FrameSpec(label: "16:00 昼42%→暮58%",   hour: 16.0, fromIdx: 1, toIdx: 2, weight: 0.58),
    FrameSpec(label: "16:30 昼24%→暮76%",   hour: 16.5, fromIdx: 1, toIdx: 2, weight: 0.76),
    FrameSpec(label: "17:00 昼10%→暮90%",   hour: 17.0, fromIdx: 1, toIdx: 2, weight: 0.90),

    // Pure Evening
    FrameSpec(label: "17:30 暮100%",        hour: 17.5, fromIdx: 2, toIdx: 2, weight: 0.00),

    // Evening -> Night (18:00 ~ 19:30)
    FrameSpec(label: "18:00 暮88%→夜12%",   hour: 18.0, fromIdx: 2, toIdx: 3, weight: 0.12),
    FrameSpec(label: "18:30 暮65%→夜35%",   hour: 18.5, fromIdx: 2, toIdx: 3, weight: 0.35),
    FrameSpec(label: "19:00 暮38%→夜62%",   hour: 19.0, fromIdx: 2, toIdx: 3, weight: 0.62),
    FrameSpec(label: "19:30 暮15%→夜85%",   hour: 19.5, fromIdx: 2, toIdx: 3, weight: 0.85),

    // Pure Night (20:00 ~ 08:00 + Dark Mode static frame)
    FrameSpec(label: "20:00 夜100%",        hour: 20.0, fromIdx: 3, toIdx: 3, weight: 0.00),
]

let lightFrameIndex = 0
let nightFrameIndex = frameSpecs.count - 1

// MARK: - sRGB <-> Linear Light LUTs

let srgbToLinear: [Float] = (0..<256).map { i in
    let c = Float(i) / 255.0
    return c <= 0.04045 ? (c / 12.92) : pow((c + 0.055) / 1.055, 2.4)
}

let linearLutSize = 4096
let linearToSrgb: [UInt8] = (0...linearLutSize).map { i in
    let l = Float(i) / Float(linearLutSize)
    let s = l <= 0.0031308 ? (12.92 * l) : (1.055 * pow(l, 1.0 / 2.4) - 0.055)
    let clamped = max(0.0, min(1.0, s))
    return UInt8((clamped * 255.0 + 0.5).rounded(.down))
}

// MARK: - Image Loading & Multi-core Linear Blending

struct PixelBuffer {
    let width: Int
    let height: Int
    let rgba: [UInt8]
}

let srgbColorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

func loadImagePixels(at path: String) -> (CGImage, PixelBuffer) {
    let url = URL(fileURLWithPath: path)
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
          let cgImg = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
        fatalError("Failed to load image: \(path)")
    }
    let w = cgImg.width
    let h = cgImg.height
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
        fatalError("Failed to create CGContext for: \(path)")
    }
    ctx.draw(cgImg, in: CGRect(x: 0, y: 0, width: w, height: h))
    return (cgImg, PixelBuffer(width: w, height: h, rgba: rgba))
}

func blendLinear(_ a: PixelBuffer, _ b: PixelBuffer, weight: Double) -> CGImage {
    precondition(a.width == b.width && a.height == b.height)
    let w = a.width
    let h = a.height
    let rowBytes = w * 4
    let wb = Float(weight)
    let wa = 1.0 - wb
    let scale = Float(linearLutSize)

    var out = [UInt8](repeating: 255, count: h * rowBytes)
    a.rgba.withUnsafeBufferPointer { ptrA in
        b.rgba.withUnsafeBufferPointer { ptrB in
            out.withUnsafeMutableBufferPointer { ptrOut in
                srgbToLinear.withUnsafeBufferPointer { toLin in
                    linearToSrgb.withUnsafeBufferPointer { toSrgb in
                        let baseA = ptrA.baseAddress!
                        let baseB = ptrB.baseAddress!
                        let baseOut = ptrOut.baseAddress!
                        let baseToLin = toLin.baseAddress!
                        let baseToSrgb = toSrgb.baseAddress!

                        DispatchQueue.concurrentPerform(iterations: h) { y in
                            var i = y * rowBytes
                            let end = i + rowBytes
                            while i < end {
                                let lr = wa * baseToLin[Int(baseA[i])]     + wb * baseToLin[Int(baseB[i])]
                                let lg = wa * baseToLin[Int(baseA[i + 1])] + wb * baseToLin[Int(baseB[i + 1])]
                                let lb = wa * baseToLin[Int(baseA[i + 2])] + wb * baseToLin[Int(baseB[i + 2])]
                                baseOut[i]     = baseToSrgb[min(linearLutSize, max(0, Int(lr * scale + 0.5)))]
                                baseOut[i + 1] = baseToSrgb[min(linearLutSize, max(0, Int(lg * scale + 0.5)))]
                                baseOut[i + 2] = baseToSrgb[min(linearLutSize, max(0, Int(lb * scale + 0.5)))]
                                baseOut[i + 3] = 255
                                i += 4
                            }
                        }
                    }
                }
            }
        }
    }

    let data = Data(out)
    let provider = CGDataProvider(data: data as CFData)!
    let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
    return CGImage(
        width: w,
        height: h,
        bitsPerComponent: 8,
        bitsPerPixel: 32,
        bytesPerRow: rowBytes,
        space: srgbColorSpace,
        bitmapInfo: bitmapInfo,
        provider: provider,
        decode: nil,
        shouldInterpolate: true,
        intent: .defaultIntent
    )!
}

func saveCropPNG(_ img: CGImage, to path: String) {
    let rect = CGRect(x: 376, y: 1788, width: 1129, height: 847)
    guard let cropped = img.cropping(to: rect) else { return }
    let url = URL(fileURLWithPath: path)
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { return }
    CGImageDestinationAddImage(dest, cropped, nil)
    CGImageDestinationFinalize(dest)
}

// MARK: - Build Metadata (apple_desktop:h24)

func buildH24Metadata() -> CGImageMetadata {
    var timeEntries: [(t: Double, i: Int)] = []
    timeEntries.append((t: 0.0, i: nightFrameIndex))
    for (idx, spec) in frameSpecs.enumerated() {
        timeEntries.append((t: spec.hour / 24.0, i: idx))
    }
    timeEntries.sort { $0.t < $1.t }

    let tiArray: [[String: Any]] = timeEntries.map { entry in
        ["i": entry.i, "t": entry.t]
    }
    let plistDict: [String: Any] = [
        "ap": [
            "l": lightFrameIndex,
            "d": nightFrameIndex
        ],
        "ti": tiArray
    ]

    let plistData = try! PropertyListSerialization.data(fromPropertyList: plistDict, format: .binary, options: 0)
    let base64Str = plistData.base64EncodedString()

    let metadata = CGImageMetadataCreateMutable()
    let ns = "http://ns.apple.com/namespace/1.0/" as CFString
    let prefix = "apple_desktop" as CFString
    var err: Unmanaged<CFError>?
    guard CGImageMetadataRegisterNamespaceForPrefix(metadata, ns, prefix, &err) else {
        fatalError("Failed to register XMP namespace: \(String(describing: err?.takeRetainedValue()))")
    }
    guard let tag = CGImageMetadataTagCreate(ns, prefix, "h24" as CFString, .string, base64Str as CFString) else {
        fatalError("Failed to create h24 metadata tag")
    }
    guard CGImageMetadataSetTagWithPath(metadata, nil, "apple_desktop:h24" as CFString, tag) else {
        fatalError("Failed to set h24 metadata tag")
    }
    return metadata
}

// MARK: - Main

print("Loading 4 5K source images from \(inputDir)...")
let loaded = sourceFiles.map { loadImagePixels(at: "\(inputDir)/\($0)") }
let sourceCGImages = loaded.map { $0.0 }
let sourceBuffers = loaded.map { $0.1 }

try FileManager.default.createDirectory(atPath: outputDir, withIntermediateDirectories: true)
if let pDir = previewDir {
    try FileManager.default.createDirectory(atPath: pDir, withIntermediateDirectories: true)
}

let outputURL = URL(fileURLWithPath: outputPath)
guard let dest = CGImageDestinationCreateWithURL(
    outputURL as CFURL,
    UTType.heic.identifier as CFString,
    frameSpecs.count,
    nil
) else {
    fatalError("Failed to create HEIC destination at \(outputPath)")
}

let metadata = buildH24Metadata()
let heicOptions: CFDictionary = [
    kCGImageDestinationLossyCompressionQuality: 0.88
] as CFDictionary

let previewIndices: Set<Int> = [2, 15, 21]

print("Generating \(frameSpecs.count) 5K frames in Linear RGB and encoding HEIC...")
for (idx, spec) in frameSpecs.enumerated() {
    autoreleasepool {
        let frameImage: CGImage
        if spec.fromIdx == spec.toIdx || spec.weight <= 0.0001 {
            frameImage = sourceCGImages[spec.fromIdx]
        } else if spec.weight >= 0.9999 {
            frameImage = sourceCGImages[spec.toIdx]
        } else {
            frameImage = blendLinear(sourceBuffers[spec.fromIdx], sourceBuffers[spec.toIdx], weight: spec.weight)
        }

        if idx == 0 {
            CGImageDestinationAddImageAndMetadata(dest, frameImage, metadata, heicOptions)
        } else {
            CGImageDestinationAddImage(dest, frameImage, heicOptions)
        }

        if let pDir = previewDir, previewIndices.contains(idx) {
            saveCropPNG(frameImage, to: "\(pDir)/crop_5k_\(String(format: "%02d", idx)).png")
        }
        print(String(format: "  [%02d] %@", idx, spec.label))
    }
}

guard CGImageDestinationFinalize(dest) else {
    fatalError("Failed to finalize HEIC output at \(outputPath)")
}

let attrs = try FileManager.default.attributesOfItem(atPath: outputPath)
let fileSize = (attrs[.size] as? NSNumber)?.int64Value ?? 0
print(String(format: "Done! Saved to %@ (%.2f MB)", outputPath, Double(fileSize) / (1024.0 * 1024.0)))
