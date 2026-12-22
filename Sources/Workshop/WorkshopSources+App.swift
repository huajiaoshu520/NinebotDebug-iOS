import Foundation

extension WorkshopSources {
    /// 沿用内置 TFT 的原始 BIN 校验。仅在本地生成时读取其明文。
    static func bundled() -> WorkshopSources {
        func plain(_ asset: FirmwareAsset) throws -> [UInt8] {
            let encrypted = try FirmwareCatalog.load(asset)
            return [UInt8](try NinebotTEA().decrypt(encrypted))
        }
        return WorkshopSources(
            stockPlain: { try plain(FirmwareCatalog.tftStock) },
            asukaMenuPlain: { try plain(FirmwareCatalog.mzMixTftEva02) },
            chirenPlain: { try plain(FirmwareCatalog.mzMixTftChiren) },
            customEva01Plain: { try plain(FirmwareCatalog.mzMixTftCustomEva01) },
            customGreenPlain: { try plain(FirmwareCatalog.mzMixTftCustomGreen) }
        )
    }
}
