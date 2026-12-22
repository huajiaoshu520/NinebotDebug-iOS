import SwiftUI
import UIKit

/// 主题工坊的实时仪表示意图，使用 240×320 逻辑坐标。
/// 拖动壁纸区可调构图（与生成时的裁切共用 offX/offY）。
struct WorkshopPreview: View {
    let theme: WorkshopTheme
    let wallpaper: UIImage?
    let wallScale: CGFloat
    @Binding var offX: CGFloat
    @Binding var offY: CGFloat
    let crosshair: Bool
    let tint: Bool
    let brightness: Double
    let speed: Int
    let hazardLit: Bool

    private struct Palette {
        let primary: Color, value: Color, bar: Color
    }

    private var palette: Palette {
        switch theme {
        case .asuka: return Palette(primary: c(0xFF5421), value: c(0xFF9B48), bar: c(0xB559FF))
        case .eva01: return Palette(primary: c(0x9CFF2F), value: .white, bar: c(0x9CFF2F))
        case .chiren: return Palette(primary: c(0xFF4D4D), value: c(0xFFB347), bar: c(0xB559FF))
        case .green: return Palette(primary: c(0xFF5D39), value: c(0xFFBA52), bar: c(0xFF5D39))
        }
    }

    private var accent: Color {
        let rgb = theme.accent
        return Color(red: rgb.r, green: rgb.g, blue: rgb.b)
    }

    private func c(_ hex: Int) -> Color {
        Color(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }

    private let wallRect = CGRect(x: 0, y: 30, width: 240, height: 118)
    // Menu8 固件用 236×118 作为偏移基准。
    private var offsetScale: CGFloat { wallRect.width / 236 }

    var body: some View {
        Canvas { context, size in
            let k = size.width / 240
            context.scaleBy(x: k, y: k)
            draw(context: &context)
        }
        .aspectRatio(240.0 / 320.0, contentMode: .fit)
        .background(Color(red: 9 / 255, green: 9 / 255, blue: 12 / 255))
        .overlay {
            if wallpaper != nil {
                GeometryReader { geometry in
                    let k = max(geometry.size.width / 240, 0.01)
                    Color.clear
                        .frame(width: wallRect.width * k, height: wallRect.height * k)
                        .contentShape(Rectangle())
                        .gesture(drag(scale: k))
                        .position(x: wallRect.midX * k, y: wallRect.midY * k)
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.white.opacity(0.12)))
        .accessibilityLabel("仪表模拟预览")
        .accessibilityValue("\(theme.title)，\(speed) km/h")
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

    @State private var dragBase: (CGFloat, CGFloat)?

    private func draw(context: inout GraphicsContext) {
        let p = palette
        let wall = wallRect

        // 壁纸区
        context.drawLayer { layer in
            layer.clip(to: Path(wall))
            if let img = wallpaper {
                let iw = CGFloat(img.size.width), ih = CGFloat(img.size.height)
                let scale = max(wall.width / iw, wall.height / ih) * wallScale
                let dw = iw * scale, dh = ih * scale
                let rect = CGRect(x: wall.minX + (wall.width - dw) / 2 + offX * offsetScale,
                                  y: wall.minY + (wall.height - dh) / 2 + offY,
                                  width: dw, height: dh)
                layer.fill(Path(wall), with: .color(.black))
                layer.draw(Image(uiImage: img), in: rect)
            } else {
                layer.fill(Path(wall), with: .linearGradient(
                    Gradient(colors: [accent.opacity(0.55), p.primary.opacity(0.25), Color.black.opacity(0.85)]),
                    startPoint: CGPoint(x: wall.minX, y: wall.minY),
                    endPoint: CGPoint(x: wall.maxX, y: wall.maxY)))
            }
            if tint {
                layer.blendMode = .multiply
                layer.fill(Path(wall), with: .color(Color(red: 150 / 255, green: 60 / 255, blue: 60 / 255).opacity(0.55)))
                layer.blendMode = .normal
                layer.fill(Path(wall), with: .color(Color(red: 90 / 255, green: 8 / 255, blue: 8 / 255).opacity(0.22)))
            }
            if crosshair {
                let ac = accent
                var path = Path()
                let mx = wall.width * 0.04, my = wall.height * 0.06
                let cx = wall.width * 0.16, cy = wall.height * 0.24
                let corners: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [(mx, my, 1, 1), (wall.width - mx, my, -1, 1),
                                                                      (mx, wall.height - my, 1, -1), (wall.width - mx, wall.height - my, -1, -1)]
                for (x, y, sx, sy) in corners {
                    path.move(to: CGPoint(x: wall.minX + x + sx * cx, y: wall.minY + y))
                    path.addLine(to: CGPoint(x: wall.minX + x, y: wall.minY + y))
                    path.addLine(to: CGPoint(x: wall.minX + x, y: wall.minY + y + sy * cy))
                }
                path.move(to: CGPoint(x: wall.midX - wall.width * 0.07, y: wall.midY))
                path.addLine(to: CGPoint(x: wall.midX + wall.width * 0.07, y: wall.midY))
                path.move(to: CGPoint(x: wall.midX, y: wall.midY - wall.height * 0.13))
                path.addLine(to: CGPoint(x: wall.midX, y: wall.midY + wall.height * 0.13))
                layer.stroke(path, with: .color(ac), lineWidth: max(1.5, wall.width / 120))
            }
        }

        drawText(&context, theme.title, x: 8, y: 3, size: 8, color: p.primary)
        drawText(&context, "BAT 33%", x: 232, y: 3, size: 7, color: p.primary, anchor: .topTrailing)
        drawText(&context, "晴 16°C", x: 8, y: 20, size: 7, color: p.primary)
        drawText(&context, "TCS  ABS  GPS", x: 232, y: 20, size: 6, color: p.primary, anchor: .topTrailing)

        // 模拟车速与转向指示灯只画在预览层。
        let arrowColor = hazardLit ? c(0x67F592) : c(0x33413A)
        drawText(&context, "⬅︎", x: 24, y: 171, size: 21, color: arrowColor, anchor: .center)
        drawText(&context, "➡︎", x: 216, y: 171, size: 21, color: arrowColor, anchor: .center)
        drawText(&context, "\(speed)", x: 120, y: 171, size: 36, color: p.value, weight: .bold, anchor: .center)
        drawText(&context, "km/h", x: 149, y: 174, size: 9, color: p.primary)

        let box = CGRect(x: 4, y: 198, width: 232, height: 42)
        context.stroke(Path(roundedRect: box, cornerRadius: 3), with: .color(p.primary.opacity(0.5)), lineWidth: 1)
        drawText(&context, "NOS · 50% 开度联动", x: 10, y: 202, size: 8, color: p.primary)
        drawText(&context, "86%", x: 230, y: 201, size: 9, color: p.value, anchor: .topTrailing)
        context.fill(Path(roundedRect: CGRect(x: 10, y: 222, width: 220, height: 8), cornerRadius: 4),
                     with: .color(p.bar.opacity(0.3)))
        context.fill(Path(roundedRect: CGRect(x: 10, y: 222, width: 220 * 0.86, height: 8), cornerRadius: 4),
                     with: .color(p.bar))

        drawText(&context, "72.83 V", x: 10, y: 248, size: 12, color: p.value, weight: .medium)
        drawText(&context, speed == 0 ? "0.0 A" : "17.2 A", x: 230, y: 248, size: 12, color: p.value, anchor: .topTrailing)
        drawText(&context, "RANGE", x: 10, y: 285, size: 7, color: p.primary)
        drawText(&context, "39.0 km", x: 230, y: 280, size: 12, color: p.value, anchor: .topTrailing)
        drawText(&context, "Menu8 · 二级菜单", x: 120, y: 305, size: 8, color: p.primary, anchor: .top)

        let screen = Path(CGRect(x: 0, y: 0, width: 240, height: 320))
        if brightness < 100 {
            context.fill(screen, with: .color(.black.opacity((100 - brightness) * 0.009)))
        } else if brightness > 100 {
            context.fill(screen, with: .color(.white.opacity((brightness - 100) * 0.004)))
        }
    }

    private func drawText(_ ctx: inout GraphicsContext, _ text: String, x: CGFloat, y: CGFloat, size: CGFloat,
                          color: Color, weight: Font.Weight = .regular, anchor: UnitPoint = .topLeading) {
        ctx.draw(Text(text).font(.system(size: size, weight: weight)).foregroundColor(color),
                 at: CGPoint(x: x, y: y), anchor: anchor)
    }
}
