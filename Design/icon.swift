// Draws the app icon: a notch with a glowing sound wave below it.
// Run: xcrun swift Design/icon.swift <output.png>
import AppKit
import SwiftUI

/// The notch, with the small outward curves where it meets the top edge.
struct Notch: Shape {
    var flare: CGFloat = 34, corner: CGFloat = 62
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: .init(x: r.minX - flare, y: r.minY))
        p.addQuadCurve(to: .init(x: r.minX, y: r.minY + flare), control: .init(x: r.minX, y: r.minY))
        p.addLine(to: .init(x: r.minX, y: r.maxY - corner))
        p.addQuadCurve(to: .init(x: r.minX + corner, y: r.maxY), control: .init(x: r.minX, y: r.maxY))
        p.addLine(to: .init(x: r.maxX - corner, y: r.maxY))
        p.addQuadCurve(to: .init(x: r.maxX, y: r.maxY - corner), control: .init(x: r.maxX, y: r.maxY))
        p.addLine(to: .init(x: r.maxX, y: r.minY + flare))
        p.addQuadCurve(to: .init(x: r.maxX + flare, y: r.minY), control: .init(x: r.maxX, y: r.minY))
        p.closeSubpath()
        return p
    }
}

func hex(_ v: UInt32) -> Color { Color(.sRGB, red: Double(v >> 16 & 255) / 255, green: Double(v >> 8 & 255) / 255, blue: Double(v & 255) / 255) }

struct Icon: View {
    let lengths: [CGFloat] = [170, 330, 460, 290, 150]
    let top: [Color] = [hex(0x5CF2FF), hex(0x5CB8FF), hex(0xA98BFF), hex(0xFF7BE5), hex(0xFFA07A)]
    let bottom: [Color] = [hex(0x1E9BFF), hex(0x4F63FF), hex(0x9A3DFF), hex(0xFF3D9A), hex(0xFF5B5B)]
    let plate = RoundedRectangle(cornerRadius: 185, style: .continuous)

    var bars: some View {
        HStack(spacing: 32) {
            ForEach(0..<5) { i in
                Capsule()
                    .fill(LinearGradient(colors: [top[i], bottom[i]], startPoint: .top, endPoint: .bottom))
                    .overlay { Capsule().strokeBorder(LinearGradient(colors: [.white.opacity(0.75), .white.opacity(0.05), .white.opacity(0.2)], startPoint: .top, endPoint: .bottom), lineWidth: 5) }
                    .frame(width: 84, height: lengths[i])
            }
        }
        .frame(height: 460)
    }

    var body: some View {
        ZStack(alignment: .top) {
            LinearGradient(colors: [hex(0x2C2768), hex(0x15113A), hex(0x080612)], startPoint: .top, endPoint: .bottom)
            HStack(spacing: -140) {
                Ellipse().fill(hex(0x1D8BFF)); Ellipse().fill(hex(0x8E3BFF)); Ellipse().fill(hex(0xFF3F8E))
            }
            .frame(width: 940, height: 460).opacity(0.5).blur(radius: 100).offset(y: 240)
            bars.blur(radius: 44).offset(y: 258)
            bars.offset(y: 258)
            Notch().fill(.black).frame(width: 430, height: 150)
                .shadow(color: .black.opacity(0.5), radius: 16, y: 8)
        }
        .frame(width: 824, height: 824)
        .clipShape(plate)
        .overlay { plate.strokeBorder(LinearGradient(colors: [.white.opacity(0.4), .white.opacity(0.08), .white.opacity(0.22)], startPoint: .top, endPoint: .bottom), lineWidth: 4) }
        .shadow(color: .black.opacity(0.32), radius: 18, y: 12)
        .frame(width: 1024, height: 1024)
    }
}

MainActor.assumeIsolated {
    let arguments = CommandLine.arguments
    let renderer = ImageRenderer(content: Icon())
    renderer.scale = 1
    let image = NSBitmapImageRep(cgImage: renderer.cgImage!)
    try! image.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: arguments[1]))
}
