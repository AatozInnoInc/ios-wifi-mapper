// picture same <a.png> <b.png>   exit 0 when both show the same screen. Blur comes out slightly differently from one
//                                launch to the next, so only clearly different pixels count.
// picture blank <a.png>          exit 0 when nothing is drawn: every pixel is about the same colour.
import CoreGraphics
import Foundation
import ImageIO

struct Picture {
  let width: Int, height: Int
  var data: [UInt8]

  init?(_ path: String) {
    guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
    (width, height) = (image.width, image.height)
    data = [UInt8](repeating: 0, count: image.width * image.height * 4)
    let drawn = data.withUnsafeMutableBytes { buffer -> Bool in
      guard let context = CGContext(data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                                    bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
      context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
      return true
    }
    guard drawn else { return nil }
  }

  /// Pixels further than `tolerance` (in any channel) from the ones `other` gives.
  func different(tolerance: Int, limit: Int, from other: (Int) -> UInt8) -> Bool {
    var count = 0
    for pixel in stride(from: 0, to: data.count, by: 4) {
      for channel in 0..<3 where abs(Int(data[pixel + channel]) - Int(other(pixel + channel))) > tolerance {
        count += 1
        if count > limit { return true }
        break
      }
    }
    return false
  }
}

let arguments = Array(CommandLine.arguments.dropFirst())
switch arguments.first {
case "same" where arguments.count == 3:
  guard let a = Picture(arguments[1]), let b = Picture(arguments[2]), a.width == b.width, a.height == b.height else { exit(1) }
  exit(a.different(tolerance: 16, limit: 20) { b.data[$0] } ? 1 : 0)
case "blank" where arguments.count == 2:
  guard let a = Picture(arguments[1]) else { exit(0) }
  exit(a.different(tolerance: 16, limit: 2000) { a.data[$0 % 4] } ? 1 : 0)
default:
  FileHandle.standardError.write(Data("usage: picture same <a.png> <b.png> | blank <a.png>\n".utf8))
  exit(2)
}
