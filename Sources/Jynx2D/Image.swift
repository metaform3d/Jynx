import CJynxImage
import JynxCore
import JynxGPU

/// Decoded pixels: 4 bytes per pixel (RGBA, straight alpha), rows top to bottom.
public struct Image: Sendable {
    public var width: Int
    public var height: Int
    public var rgba: [UInt8]

    public init(width: Int, height: Int, rgba: [UInt8]) {
        self.width = width; self.height = height; self.rgba = rgba
    }

    /// Decodes a PNG or JPEG file's bytes.
    public static func decode(_ bytes: [UInt8]) throws(ImageError) -> Image {
        guard !bytes.isEmpty, bytes.count <= Int(Int32.max) else { throw .decodeFailed("no data") }
        var width: Int32 = 0, height: Int32 = 0, channels: Int32 = 0
        let pixels = bytes.withUnsafeBufferPointer { buffer in
            stbi_load_from_memory(buffer.baseAddress, Int32(buffer.count), &width, &height, &channels, 4)
        }
        guard let pixels else {
            throw .decodeFailed(stbi_failure_reason().map { String(cString: $0) } ?? "unknown format")
        }
        defer { stbi_image_free(pixels) }
        let count = Int(width) * Int(height) * 4
        return Image(width: Int(width), height: Int(height), rgba: Array(UnsafeBufferPointer(start: pixels, count: count)))
    }
}

public enum ImageError: Error, CustomStringConvertible {
    case decodeFailed(String)

    public var description: String {
        switch self {
        case .decodeFailed(let reason): "couldn't decode the image: \(reason)"
        }
    }
}

extension GPUContext {
    /// A texture for `Canvas.drawImage` and `Sprite` from an image: premultiplies its alpha.
    public func makeImage(_ image: Image, label: String = "image") -> GPUTexture {
        var pixels = image.rgba
        for i in stride(from: 0, to: min(pixels.count, image.width * image.height * 4), by: 4) {
            let a = UInt16(pixels[i + 3])
            for c in 0..<3 { pixels[i + c] = UInt8((UInt16(pixels[i + c]) * a + 127) / 255) }
        }
        return makeTexture(width: image.width, height: image.height, pixels: pixels, label: label)
    }
}
