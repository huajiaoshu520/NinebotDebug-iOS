import CoreGraphics
import Foundation

enum WorkshopTheme: String, CaseIterable, Identifiable {
    case asuka, eva01, chiren, green, silver, glass
    var id: String { rawValue }
    var title: String {
        switch self {
        case .asuka: return "明日香 EVA-02"
        case .eva01: return "初号机 EVA-01"
        case .chiren: return "赤刃"
        case .green: return "绿色（自定义主题）"
        case .silver: return "银灰（无菜单）"
        case .glass: return "透明（菜单底包）"
        }
    }
    /// 准星配色（wsPv accent）
    var accent: (r: Double, g: Double, b: Double) {
        switch self {
        case .asuka: return (0xce / 255.0, 0x1e / 255.0, 0x09 / 255.0)
        case .eva01: return (0x7b / 255.0, 0x3f / 255.0, 0xa0 / 255.0)
        case .chiren: return (0xa0 / 255.0, 0x16 / 255.0, 0x16 / 255.0)
        case .green: return (0xa5 / 255.0, 0x3c / 255.0, 0x29 / 255.0)
        case .silver: return (0xe7 / 255.0, 0xe3 / 255.0, 0xe7 / 255.0)
        case .glass: return (0xff / 255.0, 0xc6 / 255.0, 0x99 / 255.0)
        }
    }
    var menuFixed: Bool { self != .asuka }
    static let menu8Themes: [Self] = [.asuka, .eva01, .chiren, .green]
}

enum WorkshopNos: String, CaseIterable, Identifiable {
    case power, nos50
    var id: String { rawValue }
    var title: String { self == .power ? "功率触发" : "50% 开度联动" }
}

enum WorkshopMeterMode: String, CaseIterable, Identifiable {
    case drain, surge, stock
    var id: String { rawValue }
    var title: String {
        switch self {
        case .drain: return "蓄能喷射"
        case .surge: return "功率飙升"
        case .stock: return "原厂隐藏"
        }
    }
    /// 工坊 JSON 用的 0/1/2
    var code: Int {
        switch self { case .stock: return 0; case .drain: return 1; case .surge: return 2 }
    }
}

struct WorkshopOptions {
    var theme: WorkshopTheme = .asuka
    var wallpaper: CGImage?
    var wallScale: CGFloat = 1
    var offX: CGFloat = 0
    var offY: CGFloat = 0
    var crosshair: Bool = false
    var tint: Bool = false
    var menu = true
    var custom = false
    var nos: WorkshopNos = .nos50
    var meter: WorkshopMeterMode = .drain
    var opacity = 100
    var voltCorr = -0.2

    var customSwitchable: Bool { theme == .asuka || theme == .eva01 || theme == .chiren }
    var isCustomMode: Bool { theme == .green || (customSwitchable && custom) }
    var menuSwitchable: Bool { !theme.menuFixed && !isCustomMode }
    var isTemplate: Bool { isCustomMode || theme == .chiren || (theme == .asuka && menu) }
    var supportsOpacity: Bool { !isTemplate && (theme == .glass || theme == .eva01) }
    var supportsVoltage: Bool { !isTemplate && (meter == .drain || theme != .asuka) }

    // 只有无菜单明日香能脱离蓄能布局。银灰和 50% 联动都需要该布局的前置数据。
    var availableMeters: [WorkshopMeterMode] {
        theme == .asuka && !isTemplate ? WorkshopMeterMode.allCases : [.drain]
    }
    var availableNos: [WorkshopNos] {
        if isTemplate { return [.nos50] }
        if supportsOpacity || !supportsVoltage { return [.power] }
        return WorkshopNos.allCases
    }

    // 同一套整数运算用于生成和预览，避免 RGB565 通道四舍五入出现色差。
    var panelBrightness: Int {
        100 - Int((Double(100 - opacity) * 45 / 100).rounded())
    }

    func panelRGB565(_ rgb: Int) -> Int {
        let factor = panelBrightness
        let r = ((rgb >> 11) & 31) * factor / 100
        let g = ((rgb >> 5) & 63) * factor / 100
        let b = (rgb & 31) * factor / 100
        return (r << 11) | (g << 5) | b
    }

    var wallSize: (w: Int, h: Int) {
        if isTemplate || theme == .eva01 { return (240, 118) }
        if theme == .glass { return (240, 290) }
        if theme == .silver { return (236, 160) }
        return (236, meter == .drain ? 114 : 94)
    }

    // 界面和生成器使用同一份有效设置。切换主题时不会继承不兼容的选项。
    var normalized: Self {
        var value = self
        value.custom = isCustomMode
        if !menuSwitchable { value.menu = theme != .silver }
        if !availableMeters.contains(meter) { value.meter = .drain }
        if !value.availableNos.contains(nos) { value.nos = value.isTemplate ? .nos50 : .power }
        if !value.supportsOpacity { value.opacity = 100 }
        if !value.supportsVoltage { value.voltCorr = -0.2 }
        if wallpaper == nil {
            value.tint = false
            value.crosshair = false
            value.wallScale = 1
            value.offX = 0
            value.offY = 0
        }
        return value
    }
}
