import CoreImage.CIFilterBuiltins
import SwiftUI

struct RoomQRCodeView: View {
    let url: URL
    var size: CGFloat = 224
    @State private var image: CGImage?

    var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: 1)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .accessibilityLabel("Invitation QR code. Scan with your phone camera to join this conversation.")
            } else { ProgressView() }
        }
        .frame(width: size, height: size)
        .background(.white, in: RoundedRectangle(cornerRadius: 12))
        .task(id: url) {
            image = InvitationQRCode.image(for: url)
        }
    }
}

enum InvitationQRCode {
    static func image(for url: URL) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(url.absoluteString.utf8)
        filter.correctionLevel = "M"
        guard let code = filter.outputImage else { return nil }
        // Four white modules around the symbol remain present in dark mode.
        let extent = code.extent.insetBy(dx: -4, dy: -4)
        let white = CIImage(color: .white).cropped(to: extent)
        let padded = code.composited(over: white).transformed(by: .init(scaleX: 8, y: 8))
        return CIContext().createCGImage(padded, from: padded.extent)
    }
}
