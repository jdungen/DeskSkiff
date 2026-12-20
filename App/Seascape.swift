import SwiftUI

// A stable illustration per machine, drawn locally without reading the desktop.
struct Seascape: View {
    let name: String

    private struct Palette {
        let sky, horizon, water, coast: Color

        init(_ sky: Int, _ horizon: Int, _ water: Int, _ coast: Int) {
            func color(_ rgb: Int) -> Color {
                Color(red: Double(rgb >> 16) / 255, green: Double((rgb >> 8) & 255) / 255,
                      blue: Double(rgb & 255) / 255)
            }
            self.sky = color(sky)
            self.horizon = color(horizon)
            self.water = color(water)
            self.coast = color(coast)
        }
    }

    private static let palettes = [
        Palette(0x196967, 0xffdf95, 0x066869, 0x103f50),
        Palette(0x99496d, 0xffb46c, 0xb44862, 0x44204b),
        Palette(0x16205d, 0xba98ff, 0x4129a0, 0x20134f),
        Palette(0x1259ba, 0x92ebe8, 0x006db0, 0x05355e),
        Palette(0x315087, 0xffcb9c, 0x166e92, 0x0a395b)
    ]

    var body: some View {
        let index = name.utf8.reduce(0) { ($0 * 31 + Int($1)) % Self.palettes.count }
        let palette = Self.palettes[index]
        Canvas { context, size in
            context.scaleBy(x: size.width / 320, y: size.height / 180)
            func gradient(_ top: CGFloat, _ bottom: CGFloat, _ colors: [Color]) -> GraphicsContext.Shading {
                .linearGradient(Gradient(colors: colors), startPoint: CGPoint(x: 0, y: top),
                                endPoint: CGPoint(x: 0, y: bottom))
            }
            let sky = Path(CGRect(x: 0, y: 0, width: 320, height: 180))
            context.fill(sky, with: gradient(0, 113, [palette.sky, palette.horizon]))
            if index == 2 {
                for i in 1...21 {
                    let star = CGRect(x: (101 * i) % 312, y: (37 * i) % 73, width: 1, height: 1)
                    context.fill(Path(ellipseIn: star), with: .color(.white.opacity(0.7)))
                }
            }
            let sunX: CGFloat = index == 1 || index == 4 ? 105 : 222
            let sunY: CGFloat = index == 2 ? 52 : index == 1 ? 83 : 68
            let sun: Color = index == 1 ? Color(red: 1, green: 0.92, blue: 0.65) : .white
            for radius: CGFloat in [51, 36, 22] {
                let disk = CGRect(x: sunX - radius, y: sunY - radius, width: radius * 2, height: radius * 2)
                context.fill(Path(ellipseIn: disk), with: .color(sun.opacity(radius == 22 ? 0.94 : 0.1)))
            }
            for depth in 0...2 {
                let offset = CGFloat(index * 5 - 10)
                let height = CGFloat(depth * 13)
                var path = Path()
                path.move(to: CGPoint(x: 0, y: 50 + height))
                path.addCurve(to: CGPoint(x: 174 + offset, y: 98 + height * 0.55),
                              control1: CGPoint(x: 94 - height, y: 54 + height),
                              control2: CGPoint(x: 78 + height, y: 106 + height + offset))
                path.addCurve(to: CGPoint(x: 320, y: 48 + height * 1.6),
                              control1: CGPoint(x: 228, y: 91 + height + offset),
                              control2: CGPoint(x: 249 + height, y: 67 + height))
                path.addLine(to: CGPoint(x: 320, y: 120))
                path.addLine(to: CGPoint(x: 0, y: 120))
                path.closeSubpath()
                context.fill(path, with: .color(palette.coast.opacity([0.25, 0.47, 0.83][depth])))
            }
            context.fill(Path(CGRect(x: 0, y: 114, width: 320, height: 66)),
                         with: gradient(114, 183, [palette.horizon, palette.water, palette.coast]))
            for n in 0..<30 {
                let width = CGFloat((n * 13) % 33 + 2)
                let x = sunX - width / 2 + CGFloat((n * 19) % 31 - 15)
                let line = CGRect(x: x, y: 115 + CGFloat(n) * 1.6, width: width, height: 0.9)
                context.fill(Path(roundedRect: line, cornerRadius: 0.45),
                             with: .color(sun.opacity(0.78 - Double(n) * 0.024)))
            }
            let x: CGFloat = sunX > 160 ? 115 : 206
            var sail = Path()
            sail.move(to: CGPoint(x: x, y: 125))
            sail.addLine(to: CGPoint(x: x, y: 78))
            sail.addQuadCurve(to: CGPoint(x: x - 24, y: 125), control: CGPoint(x: x - 22, y: 101))
            sail.closeSubpath()
            sail.move(to: CGPoint(x: x + 3, y: 125))
            sail.addLine(to: CGPoint(x: x + 3, y: 91))
            sail.addLine(to: CGPoint(x: x + 21, y: 123))
            sail.closeSubpath()
            sail.move(to: CGPoint(x: x - 28, y: 128))
            sail.addQuadCurve(to: CGPoint(x: x + 28, y: 126), control: CGPoint(x: x, y: 130))
            sail.addLine(to: CGPoint(x: x + 19, y: 135))
            sail.addLine(to: CGPoint(x: x - 20, y: 135))
            sail.closeSubpath()
            context.fill(sail, with: .color(.white))
            for i in 0...5 {
                let w = CGFloat(40 - i * 6)
                let reflection = CGRect(x: x - w / 2, y: 138 + CGFloat(i * 3), width: w, height: 1)
                context.fill(Path(reflection), with: .color(.white.opacity(0.5 - Double(i) * 0.08)))
            }
        }
        .accessibilityHidden(true)
    }
}
