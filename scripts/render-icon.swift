// swiftc -parse-as-library -o /tmp/render-icon scripts/render-icon.swift && /tmp/render-icon App/Resources/Assets.xcassets/AppIcon.appiconset/icon.png
import SwiftUI
import UniformTypeIdentifiers

@main @MainActor
struct RenderIcon {
    static func main() {
        let icon = ZStack {
            LinearGradient(colors: [Color(red: 0.93, green: 0.42, blue: 0.29), Color(red: 0.72, green: 0.2, blue: 0.15)], startPoint: .top, endPoint: .bottom)
            Circle().fill(Color(red: 1, green: 0.96, blue: 0.9)).frame(width: 700, height: 700)
            Circle().stroke(Color(red: 0.93, green: 0.84, blue: 0.74), lineWidth: 14).frame(width: 520, height: 520)
            Image(systemName: "fork.knife").font(.system(size: 300, weight: .semibold)).foregroundStyle(Color(red: 0.72, green: 0.2, blue: 0.15))
        }
        .frame(width: 1024, height: 1024)
        guard let drawn = ImageRenderer(content: icon).cgImage,
              // No alpha channel: App Store Connect refuses icons that have one.
              let context = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { fatalError("couldn't draw") }
        context.draw(drawn, in: CGRect(x: 0, y: 0, width: 1024, height: 1024))
        let target = CGImageDestinationCreateWithURL(URL(fileURLWithPath: CommandLine.arguments[1]) as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(target, context.makeImage()!, nil)
        guard CGImageDestinationFinalize(target) else { fatalError("couldn't write") }
    }
}
