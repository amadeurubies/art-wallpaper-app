// Makes a thumbnail for each work and finds its shape and focal point. Run through `tools/catalogue.py prepare`, not directly.
// Input on stdin: one JSON object per line, {"id", "file", "thumb", "trim": {"t","r","b","l"}?}. Output: {"id", "aspect", "focus": [x, y]}.
import AppKit
import ImageIO
import UniformTypeIdentifiers
import Vision

struct Job: Decodable { struct Trim: Decodable { var t = 0.0, r = 0.0, b = 0.0, l = 0.0 }; let id: String, file: String, thumb: String; let trim: Trim? }

func load(_ job: Job) -> CGImage? {
    let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 1600] as [CFString: Any]
    guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: job.file) as CFURL, nil),
          let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
    guard let t = job.trim else { return image }
    let w = Double(image.width), h = Double(image.height)
    return image.cropping(to: CGRect(x: w * t.l, y: h * t.t, width: w * (1 - t.l - t.r), height: h * (1 - t.t - t.b)).integral)
}

/// The centre of what draws the eye, pulled a third of the way back to the middle so crops stay balanced. Measured from the top left.
func focus(_ image: CGImage) -> [Double] {
    let request = VNGenerateAttentionBasedSaliencyImageRequest()
    try? VNImageRequestHandler(cgImage: image).perform([request])
    guard let boxes = request.results?.first?.salientObjects, !boxes.isEmpty else { return [0.5, 0.5] }
    let total = boxes.reduce(0) { $0 + Double($1.confidence) }
    let x = boxes.reduce(0) { $0 + $1.boundingBox.midX * Double($1.confidence) } / total
    let y = 1 - boxes.reduce(0) { $0 + $1.boundingBox.midY * Double($1.confidence) } / total
    return [x, y].map { ((0.5 + ($0 - 0.5) * 0.67) * 100).rounded() / 100 }
}

func writeThumbnail(_ image: CGImage, _ path: String) -> Bool {
    let scale = min(1, 480 / Double(max(image.width, image.height))), w = Int((Double(image.width) * scale).rounded()), h = Int((Double(image.height) * scale).rounded())
    guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
    c.interpolationQuality = .high; c.setFillColor(.white); c.fill(CGRect(x: 0, y: 0, width: w, height: h)); c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    // Drawing into a new bitmap leaves behind any metadata in the original file.
    guard let small = c.makeImage(), let out = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { return false }
    CGImageDestinationAddImage(out, small, [kCGImageDestinationLossyCompressionQuality: 0.72] as CFDictionary)
    return CGImageDestinationFinalize(out)
}

while let line = readLine() {
    guard let job = try? JSONDecoder().decode(Job.self, from: Data(line.utf8)) else { FileHandle.standardError.write(Data("could not read: \(line)\n".utf8)); continue }
    autoreleasepool {
        guard let image = load(job), writeThumbnail(image, job.thumb) else { FileHandle.standardError.write(Data("could not open the picture for \(job.id)\n".utf8)); return }
        let result: [String: Any] = ["id": job.id, "aspect": (Double(image.width) / Double(image.height) * 1000).rounded() / 1000, "focus": focus(image)]
        print(String(decoding: try! JSONSerialization.data(withJSONObject: result), as: UTF8.self))
    }
}
