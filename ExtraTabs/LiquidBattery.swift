import AppKit
import SwiftUI

/// A battery on its side: liquid comes in from the adapter on the left and goes out to the Mac on the right.
struct LiquidBattery: View {
    static let adapterColor = Color(red: 0.25, green: 0.78, blue: 1)
    static let batteryColor = Color(red: 0.2, green: 0.84, blue: 0.42)
    static let lowColor = Color(red: 1, green: 0.35, blue: 0.3)

    let reading: BatteryReading
    let limit: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var color: Color { reading.level <= 20 ? Self.lowColor : Self.batteryColor }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 2) {
                Image(systemName: "powerplug.fill").font(.system(size: 11)).foregroundStyle(reading.pluggedIn ? Self.adapterColor : .gray)
                Text(reading.pluggedIn ? watts(reading.powerIn) : "Unplugged")
                    .font(.system(size: reading.pluggedIn ? 11 : 8.5, weight: .semibold))
                    .foregroundStyle(reading.pluggedIn ? .white : .gray)
            }
            .frame(width: 50)

            Tank(contents: .init(level: reading.level, limit: limit, powerIn: reading.powerIn, fromAdapter: reading.outFromAdapter,
                                 fromBattery: reading.outFromBattery, color: color, moving: !reduceMotion))
            .overlay {
                VStack(spacing: 0) {
                    Text("\(reading.level)%").font(.system(size: 14, weight: .bold))
                    Text(net).font(.system(size: 9, weight: .semibold)).opacity(0.85)
                }
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.6), radius: 2)
            }

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Image(systemName: "laptopcomputer").font(.system(size: 10)).foregroundStyle(.gray)
                    Text(watts(reading.powerOut)).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
                }
                if reading.outFromAdapter > 0.05 { share(reading.outFromAdapter, "adapter", Self.adapterColor) }
                if reading.outFromBattery > 0.05 { share(reading.outFromBattery, "battery", color) }
            }
            .frame(width: 72, alignment: .leading)
            .padding(.leading, 5)
        }
        .monospacedDigit()
        .lineLimit(1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(watts(reading.powerIn)) in from the adapter. \(watts(reading.powerOut)) out to your Mac: \(watts(reading.outFromAdapter)) from the adapter and \(watts(reading.outFromBattery)) from the battery.")
    }

    /// What the battery itself gains or loses once both flows are counted.
    private var net: String {
        abs(reading.batteryWatts) < 0.1 ? "steady" : String(format: "%@%.1f W", reading.batteryWatts > 0 ? "+" : "−", abs(reading.batteryWatts))
    }

    private func share(_ value: Double, _ name: String, _ color: Color) -> some View {
        HStack(spacing: 3) {
            Circle().fill(color).frame(width: 5, height: 5)
            Text(String(format: "%.1f %@", value, name)).font(.system(size: 9, weight: .medium)).foregroundStyle(.gray)
        }
    }

}

/// The moving part. The system animates these layers by itself, so the app does no work per frame.
/// A SwiftUI TimelineView used a whole processor core for the same picture.
private struct Tank: NSViewRepresentable {
    let contents: TankView.Contents

    func makeNSView(context: Context) -> TankView { TankView() }
    func updateNSView(_ view: TankView, context: Context) { view.contents = contents }
}

final class TankView: NSView {
    struct Contents: Equatable {
        var level = 0, limit = 100
        var powerIn = 0.0, fromAdapter = 0.0, fromBattery = 0.0
        var color = Color.green
        var moving = true
    }

    var contents = Contents() { didSet { if contents != oldValue { needsLayout = true } } }
    override var isFlipped: Bool { true }

    override init(frame: NSRect) { super.init(frame: frame); wantsLayer = true }
    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); needsLayout = true }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); needsLayout = true }

    override func layout() {
        super.layout()
        guard let layer, bounds.width > 60 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.sublayers?.forEach { $0.removeFromSuperlayer() }
        build(in: layer)
        CATransaction.commit()
    }

    private func build(in root: CALayer) {
        let pipe: CGFloat = 20, cap: CGFloat = 4, middle = bounds.midY
        let shell = CGRect(x: pipe, y: 1, width: bounds.width - pipe * 2 - cap, height: bounds.height - 2)
        let liquid = NSColor(contents.color), adapter = NSColor(LiquidBattery.adapterColor)

        root.addSublayer(tube(CGRect(x: 0, y: middle - 8, width: pipe, height: 16), [(contents.powerIn, adapter)]))
        root.addSublayer(tube(CGRect(x: shell.maxX + cap, y: middle - 8, width: pipe, height: 16), [(contents.fromAdapter, adapter), (contents.fromBattery, liquid)]))
        root.addSublayer(block(CGRect(x: shell.maxX, y: middle - 11, width: cap, height: 22), .white.withAlphaComponent(0.45), radius: 1.5))

        let body = block(shell, .white.withAlphaComponent(0.07), radius: 11)
        body.cornerCurve = .continuous
        root.addSublayer(body)

        let tank = clear(shell.insetBy(dx: 3, dy: 3))
        tank.masksToBounds = true
        tank.cornerRadius = 8
        root.addSublayer(tank)
        let size = tank.bounds.size, edge = size.width * CGFloat(min(max(contents.level, 0), 100)) / 100
        let flow = max(contents.powerIn, contents.fromBattery)
        // More power moving through means a livelier surface.
        let swell = 1.2 + CGFloat(min(flow / 25, 1)) * 1.8

        tank.addSublayer(wave(edge, size.height, swell, liquid.withAlphaComponent(0.4), seconds: 3.7))
        tank.addSublayer(wave(edge - 3, size.height, swell, liquid.withAlphaComponent(0.8), seconds: -2.6))
        if contents.powerIn > 0.1 {
            // The adapter's liquid spreads out as it is pushed in.
            let push = CAGradientLayer()
            push.colors = [adapter.withAlphaComponent(0.9).cgColor, adapter.withAlphaComponent(0).cgColor]
            push.startPoint = .init(x: 0, y: 0.5)
            push.endPoint = .init(x: 1, y: 0.5)
            push.anchorPoint = .zero
            push.bounds = CGRect(x: 0, y: 0, width: min(max(edge - 3, 0), 36), height: size.height)
            animate(push, "transform.scale.x", 0.8, 1, seconds: 1.6, back: true)
            tank.addSublayer(push)
        }
        if flow > 0.1, edge > 16 { bubbles(edge - 8, size.height, flow).forEach(tank.addSublayer) }
        // A soft shine along the top, like glass.
        tank.addSublayer(block(CGRect(x: 5, y: 3, width: size.width - 10, height: 4), .white.withAlphaComponent(0.16), radius: 2))

        if contents.limit < 100 {
            let line = CAShapeLayer(), x = tank.frame.minX + size.width * CGFloat(contents.limit) / 100
            line.path = CGPath(rect: .init(x: x, y: tank.frame.minY, width: 0, height: size.height), transform: nil)
            line.strokeColor = NSColor.white.withAlphaComponent(0.35).cgColor
            line.lineWidth = 1
            line.lineDashPattern = [2, 3]
            root.addSublayer(line)
        }
        let rim = clear(shell)
        rim.cornerRadius = 11
        rim.cornerCurve = .continuous
        rim.borderWidth = 1.5
        rim.borderColor = NSColor.white.withAlphaComponent(0.45).cgColor
        root.addSublayer(rim)
    }

    /// Liquid with a rippling right edge. The ripple repeats, so sliding it by one length looks endless.
    private func wave(_ edge: CGFloat, _ height: CGFloat, _ swell: CGFloat, _ color: NSColor, seconds: Double) -> CALayer {
        let length = height * 0.9, path = CGMutablePath()
        path.move(to: .init(x: -10, y: -length))
        for y in stride(from: -length, through: height + length, by: 2) {
            let turn = y / length * 2 * .pi
            path.addLine(to: .init(x: edge + swell * (sin(turn) + 0.45 * sin(turn * 2 + 1)), y: y))
        }
        path.addLine(to: .init(x: -10, y: height + length))
        path.closeSubpath()
        let layer = CAShapeLayer()
        layer.path = path
        layer.fillColor = color.cgColor
        animate(layer, "transform.translation.y", seconds > 0 ? 0 : length, seconds > 0 ? length : 0, seconds: abs(seconds))
        return layer
    }

    private func bubbles(_ reach: CGFloat, _ height: CGFloat, _ flow: Double) -> [CALayer] {
        (0..<9).map { index in
            let seed = (Double(index) * 0.618).truncatingRemainder(dividingBy: 1), radius = 1 + CGFloat(index % 3) * 0.7
            let y = 5 + (height - 10) * CGFloat((seed * 7.3).truncatingRemainder(dividingBy: 1))
            let bubble = block(CGRect(x: reach * seed, y: y - radius, width: radius * 2, height: radius * 2), .white, radius: radius)
            bubble.opacity = 0.3
            let seconds = (14 - min(flow, 40) / 4) * (0.8 + seed * 0.5)
            animate(bubble, "position.x", 0, reach, seconds: seconds, offset: seed)
            fade(bubble, seconds: seconds, offset: seed)
            return bubble
        }
    }

    /// A pipe holding one stream per source. Each stream is as thick as its share of the power.
    private func tube(_ rect: CGRect, _ streams: [(watts: Double, color: NSColor)]) -> CALayer {
        let pipe = clear(rect)
        pipe.backgroundColor = NSColor.white.withAlphaComponent(0.1).cgColor
        let flowing = streams.filter { $0.watts > 0.05 }, total = flowing.reduce(0) { $0 + $1.watts }
        var y: CGFloat = 2
        for stream in flowing {
            let height = (rect.height - 4) * stream.watts / total, gap: CGFloat = 12
            let band = block(CGRect(x: 0, y: y, width: rect.width, height: height), stream.color.withAlphaComponent(0.75), radius: 0)
            band.masksToBounds = true
            // Bright pulses move left to right, faster with more power.
            let pulses = CAShapeLayer(), path = CGMutablePath(), thick = max(height * 0.4, 1)
            for x in stride(from: -gap, to: rect.width + gap, by: gap) {
                path.addRoundedRect(in: .init(x: x, y: (height - thick) / 2, width: 7, height: thick), cornerWidth: min(thick / 2, 3.5), cornerHeight: thick / 2)
            }
            pulses.path = path
            pulses.fillColor = NSColor.white.withAlphaComponent(0.55).cgColor
            animate(pulses, "transform.translation.x", 0, gap, seconds: Double(gap) / (8 + min(stream.watts, 60) * 0.9))
            band.addSublayer(pulses)
            pipe.addSublayer(band)
            y += height
        }
        return pipe
    }

    // MARK: Pieces

    private func clear(_ frame: CGRect) -> CALayer { let layer = CALayer(); layer.frame = frame; return layer }

    private func block(_ frame: CGRect, _ color: NSColor, radius: CGFloat) -> CALayer {
        let layer = clear(frame)
        layer.backgroundColor = color.cgColor
        layer.cornerRadius = radius
        return layer
    }

    private func animate(_ layer: CALayer, _ key: String, _ from: CGFloat, _ to: CGFloat, seconds: Double, back: Bool = false, offset: Double = 0) {
        let motion = CABasicAnimation(keyPath: key)
        motion.fromValue = from
        motion.toValue = to
        motion.autoreverses = back
        run(motion, on: layer, seconds, offset)
    }

    private func fade(_ layer: CALayer, seconds: Double, offset: Double) {
        let motion = CAKeyframeAnimation(keyPath: "opacity")
        motion.values = [0, 0.45, 0.45, 0]
        run(motion, on: layer, seconds, offset)
    }

    private func run(_ motion: CAPropertyAnimation, on layer: CALayer, _ seconds: Double, _ offset: Double) {
        guard contents.moving else { return }
        motion.duration = seconds
        motion.repeatCount = .infinity
        motion.isRemovedOnCompletion = false
        // Slow liquid looks the same at 20 frames a second, and each frame costs the display process.
        motion.preferredFrameRateRange = .init(minimum: 15, maximum: 20, preferred: 20)
        // Counting from a fixed moment keeps the motion in step when new readings redraw the layers.
        motion.beginTime = 1 - offset * seconds
        layer.add(motion, forKey: motion.keyPath)
    }
}

extension BatteryReading {
    /// What the adapter supplies, whether it ends up in the battery or goes straight to the Mac.
    var powerIn: Double { pluggedIn ? max(adapterWatts, 0) : 0 }
    var outFromBattery: Double { max(-batteryWatts, 0) }
    var outFromAdapter: Double { min(max(macWatts - outFromBattery, 0), powerIn) }
    var powerOut: Double { outFromBattery + outFromAdapter }
}

func watts(_ value: Double) -> String { String(format: "%.1f W", max(0, value)) }
