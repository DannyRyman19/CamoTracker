// Cuts a gun out of its background (Vision's subject lifting, as Photos
// does it), for the gun pictures that came as screenshots or renders on a
// dark frame: Vanguard's and Cold War's.
//
//   swift MW4CamoTracker/Tools/games/cut_out_guns.swift <out folder> <picture>...
//
// Writes each picture to the out folder under its own name, the background
// transparent and the picture trimmed to the gun at 2:1. A picture Vision
// finds no subject in is reported and left alone.
import AppKit
import CoreImage
import Vision

let arguments = CommandLine.arguments
guard arguments.count > 2 else { print("usage: cut_out_guns.swift <out folder> <picture>..."); exit(1) }
let out = URL(fileURLWithPath: arguments[1], isDirectory: true)
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
let context = CIContext()

for path in arguments.dropFirst(2) {
    let url = URL(fileURLWithPath: path)
    guard let source = CIImage(contentsOf: url) else { print("unreadable: \(path)"); continue }
    let request = VNGenerateForegroundInstanceMaskRequest()
    let handler = VNImageRequestHandler(ciImage: source)
    do {
        try handler.perform([request])
        guard let result = request.results?.first, !result.allInstances.isEmpty else { print("no subject: \(url.lastPathComponent)"); continue }
        let buffer = try result.generateMaskedImage(ofInstances: result.allInstances, from: handler, croppedToInstancesExtent: true)
        let cut = CIImage(cvPixelBuffer: buffer)
        // On a 2:1 canvas with a little air round it, like the other games' renders
        let width = max(cut.extent.width * 1.06, cut.extent.height * 1.1 * 2)
        let height = width / 2
        let scale = min(1, 1024 / width)
        let placed = cut
            .transformed(by: CGAffineTransform(translationX: -cut.extent.minX + (width - cut.extent.width) / 2,
                                               y: -cut.extent.minY + (height - cut.extent.height) / 2))
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let canvas = CGRect(x: 0, y: 0, width: (width * scale).rounded(), height: (height * scale).rounded())
        guard let image = context.createCGImage(placed, from: canvas, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!) else {
            print("could not draw: \(url.lastPathComponent)"); continue
        }
        let rep = NSBitmapImageRep(cgImage: image)
        try rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent(url.lastPathComponent))
    } catch {
        print("failed: \(url.lastPathComponent): \(error.localizedDescription)")
    }
}
