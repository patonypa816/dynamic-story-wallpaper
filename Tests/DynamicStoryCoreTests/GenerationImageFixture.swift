import Foundation
@testable import DynamicStoryCore

func generationTestPNG(_ shade: UInt8 = 32) throws -> Data {
    let width = 32
    let height = 18
    let rgba = Array(repeating: shade, count: width * height * 4)
    let pixels = PixelBuffer(width: width, height: height, rgba: rgba)
    return try ImageCodec.encodePNG(ImageCodec.makeCGImage(from: pixels))
}
