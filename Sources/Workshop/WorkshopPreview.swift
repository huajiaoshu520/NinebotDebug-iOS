import SwiftUI
import UIKit

/// 仪表和壁纸编辑区共用裁切、准星和拖动逻辑。偏移单位与生成时相同。
struct WorkshopWallpaper: View {
    let options: WorkshopOptions
    @Binding var offX: CGFloat
    @Binding var offY: CGFloat
    var originalImage: CGImage? = nil
    @State private var dragBase: (CGFloat, CGFloat)?

    private var wall: CGRect {
        let size = options.wallSize
        return CGRect(x: 0, y: 0, width: CGFloat(size.w), height: CGFloat(size.h))
    }

    private var accent: Color {
        let rgb = options.theme.accent
        return Color(red: rgb.r, green: rgb.g, blue: rgb.b)
    }

    // 模板的实际宽度为 240，但横向偏移沿用 236 的基准。
    private var offsetScale: CGFloat { options.isTemplate ? wall.width / 236 : 1 }

    var body: some View {
        Canvas { context, size in
            let k = size.width / wall.width
            context.scaleBy(x: k, y: k)
            draw(context: &context)
        }
        .aspectRatio(wall.width / wall.height, contentMode: .fit)
        .background(Color.black)
        .clipped()
        .overlay {
            if options.wallpaper != nil {
                GeometryReader { geometry in
                    Color.clear
                        .contentShape(Rectangle())
                        .gesture(drag(scale: max(geometry.size.width / wall.width, 0.01)))
                }
            }
        }
    }

    private func drag(scale: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { v in
                if dragBase == nil { dragBase = (offX, offY) }
                if let base = dragBase {
                    offX = min(120, max(-120, base.0 + v.translation.width / (scale * offsetScale)))
                    offY = min(120, max(-120, base.1 + v.translation.height / scale))
                }
            }
            .onEnded { _ in dragBase = nil }
    }

    private func draw(context: inout GraphicsContext) {
        guard let image = options.wallpaper else {
            if let originalImage {
                context.draw(Image(decorative: originalImage, scale: 1), in: wall)
                return
            }
            context.fill(Path(wall), with: .linearGradient(
                Gradient(colors: [accent.opacity(0.65), accent.opacity(0.25), .black]),
                startPoint: .zero, endPoint: CGPoint(x: wall.width, y: wall.height)))
            return
        }
        let iw = CGFloat(image.width), ih = CGFloat(image.height)
        let scale = max(wall.width / iw, wall.height / ih) * options.wallScale
        let dw = iw * scale, dh = ih * scale
        let rect = CGRect(x: (wall.width - dw) / 2 + options.offX * offsetScale,
                          y: (wall.height - dh) / 2 + options.offY,
                          width: dw, height: dh)
        context.draw(Image(decorative: image, scale: 1), in: rect)
        if options.tint {
            context.blendMode = .multiply
            context.fill(Path(wall), with: .color(Color(red: 150 / 255, green: 60 / 255, blue: 60 / 255).opacity(0.55)))
            context.blendMode = .normal
            context.fill(Path(wall), with: .color(Color(red: 90 / 255, green: 8 / 255, blue: 8 / 255).opacity(0.22)))
        }
        if options.crosshair {
            var path = Path()
            let mx = wall.width * 0.04, my = wall.height * 0.06
            let cx = wall.width * 0.16, cy = wall.height * 0.24
            let corners: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [
                (mx, my, 1, 1), (wall.width - mx, my, -1, 1),
                (mx, wall.height - my, 1, -1), (wall.width - mx, wall.height - my, -1, -1)
            ]
            for (x, y, sx, sy) in corners {
                path.move(to: CGPoint(x: x + sx * cx, y: y))
                path.addLine(to: CGPoint(x: x, y: y))
                path.addLine(to: CGPoint(x: x, y: y + sy * cy))
            }
            path.move(to: CGPoint(x: wall.midX - wall.width * 0.07, y: wall.midY))
            path.addLine(to: CGPoint(x: wall.midX + wall.width * 0.07, y: wall.midY))
            path.move(to: CGPoint(x: wall.midX, y: wall.midY - wall.height * 0.13))
            path.addLine(to: CGPoint(x: wall.midX, y: wall.midY + wall.height * 0.13))
            context.stroke(path, with: .color(accent), lineWidth: 2)
        }
    }
}

/// 240×320 仪表示意。模拟状态只参与绘制，不进入固件选项。
struct WorkshopPreview: View {
    let options: WorkshopOptions
    let originalImage: CGImage?
    @Binding var offX: CGFloat
    @Binding var offY: CGFloat
    let brightness: Double
    let speed: Int
    let hazardLit: Bool

    private struct Palette {
        let primary: Color, value: Color, bar: Color
    }

    private var palette: Palette {
        switch options.theme {
        case .asuka: return Palette(primary: c(0xFF5421), value: c(0xFF9B48), bar: c(0xB559FF))
        case .eva01: return Palette(primary: c(0x9CFF2F), value: .white, bar: c(0x9CFF2F))
        case .chiren: return Palette(primary: c(0xFF4D4D), value: c(0xFFB347), bar: c(0xB559FF))
        case .green: return Palette(primary: c(0xFF5D39), value: c(0xFFBA52), bar: c(0xFF5D39))
        case .glass: return Palette(primary: c(0xFFC699, tone), value: c(0xFFFFFF, tone), bar: c(0xFFCA99))
        case .silver: return Palette(primary: .white, value: .white, bar: c(0x5A5DFF))
        }
    }

    // 原「底板透明度」实际调整 RGB565 颜色，最多压暗 45%。
    private var tone: Double {
        Double(options.panelBrightness) / 100
    }

    private func c(_ hex: Int, _ level: Double = 1) -> Color {
        Color(red: Double((hex >> 16) & 255) / 255 * level,
              green: Double((hex >> 8) & 255) / 255 * level,
              blue: Double(hex & 255) / 255 * level)
    }

    private var wallRect: CGRect {
        let size = options.wallSize
        let y: CGFloat
        switch options.theme {
        case .silver: y = 32
        case .asuka where !options.menu: y = 121
        default: y = 30
        }
        return CGRect(x: (240 - CGFloat(size.w)) / 2, y: y, width: CGFloat(size.w), height: CGFloat(size.h))
    }

    var body: some View {
        GeometryReader { geometry in
            let k = geometry.size.width / 240
            WorkshopWallpaper(options: options, offX: $offX, offY: $offY, originalImage: originalImage)
                .frame(width: wallRect.width * k, height: wallRect.height * k)
                .position(x: wallRect.midX * k, y: wallRect.midY * k)
            Canvas { context, _ in
                context.scaleBy(x: k, y: k)
                draw(context: &context)
            }
            .allowsHitTesting(false)
        }
        .aspectRatio(240.0 / 320.0, contentMode: .fit)
        .background(c(0x09090C))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.white.opacity(0.12)))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("仪表模拟预览")
        .accessibilityValue("\(options.theme.title)，\(options.meter.title)，\(speed) km/h")
    }

    private func drawBase(_ context: inout GraphicsContext) {
        if options.theme == .eva01 && options.supportsOpacity {
            let panels: [(CGRect, Int)] = [
                (CGRect(x: 1, y: 147, width: 238, height: 173), 0x0801),
                (CGRect(x: 2, y: 175, width: 236, height: 144), 0x79F4),
                (CGRect(x: 3, y: 176, width: 234, height: 142), 0x1805)
            ]
            for (rect, rgb) in panels {
                let adjusted = options.panelRGB565(rgb)
                let r = Double((adjusted >> 11) & 31) / 31
                let g = Double((adjusted >> 5) & 63) / 63
                let b = Double(adjusted & 31) / 31
                context.fill(Path(rect), with: .color(Color(red: r, green: g, blue: b)))
            }
        } else if options.theme == .asuka && !options.menu {
            context.stroke(Path(wallRect), with: .color(c(0xCE1E09)), lineWidth: 1.5)
        }
    }

    private func draw(context: inout GraphicsContext) {
        let p = palette
        let power = speed == 0 ? 0.0 : 12.5
        let powerText = String(format: "%.1f kW", power)
        let menu = options.isCustomMode ? "Menu8 · 二级菜单" : (options.menu ? "二级菜单" : "")
        drawBase(&context)
        drawText(&context, options.theme.title, x: 8, y: 3, size: 8, color: p.primary, weight: .semibold)
        drawText(&context, "BAT 33%", x: 232, y: 3, size: 7, color: p.primary, anchor: .topTrailing)
        drawText(&context, "晴 16°C", x: 8, y: 18, size: 7, color: p.primary)
        drawText(&context, options.theme == .silver ? "POWER  \(powerText)" : menu,
                 x: 120, y: 18, size: 7, color: p.primary, anchor: .top)
        drawText(&context, "TCS  ABS  GPS", x: 232, y: 18, size: 6, color: p.primary, anchor: .topTrailing)

        // 按不同的壁纸高度排布车速、功率和 NOS，避免遮住非全屏壁纸。
        let speedY: CGFloat
        let powerY: CGFloat?
        switch options.theme {
        case .glass:
            speedY = 78
            powerY = 138
            context.addFilter(.shadow(color: .black, radius: 2))
        case .silver:
            speedY = 214
            powerY = nil
        case .asuka where !options.menu:
            speedY = 61
            powerY = 97
        case .eva01 where options.supportsOpacity:
            speedY = 204
            powerY = 161
        default:
            speedY = 172
            powerY = 209
        }
        let arrowColor = hazardLit ? c(0x67F592) : c(0x33413A)
        drawText(&context, "⬅︎", x: 24, y: speedY, size: 21, color: arrowColor, anchor: .center)
        drawText(&context, "➡︎", x: 216, y: speedY, size: 21, color: arrowColor, anchor: .center)
        drawText(&context, "\(speed)", x: 120, y: speedY, size: 36, color: p.value, weight: .bold, anchor: .center)
        drawText(&context, "km/h", x: 149, y: speedY + 3, size: 9, color: p.primary)

        if let y = powerY {
            drawText(&context, "POWER", x: 10, y: y - 5, size: 8, color: p.primary)
            drawBar(&context, rect: CGRect(x: 52, y: y - 2, width: 120, height: 5), fraction: power / 15)
            drawText(&context, powerText, x: 230, y: y - 7, size: 10, color: p.value, anchor: .topTrailing)
        }
        if options.meter != .stock {
            let y: CGFloat = options.theme == .glass ? 220 : 239
            let box = CGRect(x: 5, y: y, width: 230, height: 31)
            context.stroke(Path(roundedRect: box, cornerRadius: 4), with: .color(p.primary.opacity(0.55)), lineWidth: 1)
            let trigger = options.nos == .nos50 ? "50% 开度联动" : "功率触发"
            let percent = options.meter == .surge ? 100 : 86
            drawText(&context, "NOS · \(options.meter.title) · \(trigger)", x: 11, y: y + 4, size: 8, color: p.primary)
            drawText(&context, "\(percent)%", x: 229, y: y + 3, size: 9, color: p.value, anchor: .topTrailing)
            drawBar(&context, rect: CGRect(x: 11, y: y + 18, width: 218, height: 7), fraction: Double(percent) / 100)
        }

        let volt = 72.83 + (options.supportsVoltage ? options.voltCorr : 0)
        let amp = power * 1000 / volt
        let values = [("VOLT", String(format: "%.2f V", volt)), ("AMP", String(format: "%.1f A", amp)), ("RANGE", "39.0 km")]
        for (i, item) in values.enumerated() {
            let x = CGFloat(40 + i * 80)
            drawText(&context, item.0, x: x, y: 281, size: 7, color: p.primary, anchor: .top)
            drawText(&context, item.1, x: x, y: 294, size: 12, color: p.value, weight: .medium, anchor: .top)
        }

        let screen = Path(CGRect(x: 0, y: 0, width: 240, height: 320))
        if brightness < 100 {
            context.fill(screen, with: .color(.black.opacity((100 - brightness) * 0.009)))
        } else if brightness > 100 {
            context.fill(screen, with: .color(.white.opacity((brightness - 100) * 0.004)))
        }
    }

    private func drawBar(_ context: inout GraphicsContext, rect: CGRect, fraction: Double) {
        let radius = rect.height / 2
        context.fill(Path(roundedRect: rect, cornerRadius: radius), with: .color(palette.bar.opacity(0.3)))
        var fill = rect
        fill.size.width *= CGFloat(fraction)
        context.fill(Path(roundedRect: fill, cornerRadius: radius), with: .color(palette.bar))
    }

    private func drawText(_ ctx: inout GraphicsContext, _ text: String, x: CGFloat, y: CGFloat, size: CGFloat,
                          color: Color, weight: Font.Weight = .regular, anchor: UnitPoint = .topLeading) {
        ctx.draw(Text(text).font(.system(size: size, weight: weight)).foregroundColor(color),
                 at: CGPoint(x: x, y: y), anchor: anchor)
    }
}
