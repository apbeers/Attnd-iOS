// The customer journey (scripts/ci/journey.py): prints the payload of the QR code in a PNG, with Core Image's
// detector (macOS, `xcrun swift scripts/ci/journey_qr.swift <png>`). Exit 1 when there is none.
import CoreImage
import Foundation

guard CommandLine.arguments.count == 2, let image = CIImage(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])) else {
    FileHandle.standardError.write(Data("usage: journey_qr.swift <png> (an image file)\n".utf8))
    exit(1)
}
let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])
let payloads = (detector?.features(in: image) ?? []).compactMap { ($0 as? CIQRCodeFeature)?.messageString }
guard let payload = payloads.first else {
    FileHandle.standardError.write(Data("no QR code found\n".utf8))
    exit(1)
}
print(payload)
