# NinebotDebug for iOS（九号调试 · iOS 原生移植）

上游 Android 项目 [EVWD1337/NinebotDebug](https://github.com/EVWD1337/NinebotDebug) 的 iOS 重写版：
SwiftUI 界面 + CoreBluetooth，协议层（Encryption2 / TEA / IAP）与 Java 版逐函数对应。

> ⚠️ 这是会写车辆固件的工具。刷错板型、写错包或中途断电都可能让仪表无法启动。
> 请只在自有车辆、可回滚的前提下使用，并遵守当地关于电动自行车限速的法规。

## Build 136 的两种安装包

三标签界面基于 [swaggyleo 提交的 PR #15](https://github.com/huajiaoshu520/NinebotDebug-iOS/pull/15) 适配。感谢贡献。

| 安装包 | 应用标识 | 功能 |
| --- | --- | --- |
| 常规版 | `com.reawork.tftpatcher` | 新的刷机、调校、设置三个标签，沿用 Build 130 传输流程和内置固件 |
| 商店版 | `com.reawork.tftpatcher.shop` | 支持 MiOS 社区投稿市场、交互预览、传输实时活动、刷后回读版本和仪表存储管理 |

商店版可与常规版并存。应用标识不同，首次安装需要在商店版内单独完成车辆认证。两个包均需自行签名。商店版重签时请保留并签署 TransferWidget 扩展。实时活动需要支持该功能的系统和授权，灵动岛还需机型支持，应用内仍有进度显示。传输时请保持前台。

在 macOS 安装 Xcode 与 XcodeGen 后，在项目根目录运行 `./scripts/build-public-pair.sh`，两个未签名 IPA 输出到 `build/unsigned/`。脚本只在本地打包，遇到同名文件会停止。单独生成商店版工程可用 `xcodegen generate --spec project-shop.yml`，切回常规版用 `xcodegen generate`。两种配置公用源码，只有商店版启用 THEME_STORE。

### 发布与下载

常规版和商店版共用一个 GitHub Release。两版的「更新」按钮都打开该发布页。下载时，原常规版用户选择 `NinebotDebug-iOS-<版本>-build<构建号>-unsigned.ipa`，商店版用户选择文件名以 `-shop-unsigned.ipa` 结尾的附件。

发布时同步更新两份工程配置的版本和构建号，在同一份草稿里上传两份已校验的 IPA。两份附件均与本地 SHA-256 一致后再公开。保留历史版本和原有附件。本地测试包、独立测试固件不放入发布附件。

### 商店版内置的八槽测试固件

在「刷机 → 车型与校验」选择 MMAX2 110P。未连接时可展开「内置固件校验」浏览版本。认证后，选择「TFT 彩屏」，展开与硬件和固件匹配的版本。每组保留原先的两个选项，第三项是「八槽主题上传＋投屏小窗开关」。这两个新增测试包只打入商店版的 Market8 目录。常规版和商店版原有的 35 份固件资源均未替换。

| 版本 | 来源与大小 | 新增文件的 SHA-256 |
| --- | --- | --- |
| 2.5.17 | M3 95C 参考小窗版，4,084,224 字节 | `aa391bca03a6831585594d67d9e5ae29f5bc3f33780d4ed37277bbabaec86e50` |
| 2.6.2 | MMAX2 110P 小窗版，4,048,160 字节 | `8b160bc7a4ef75cdf92fb4400e644e260b2a65fe68037cf05b97cbaa8141eaa9` |

**两款均为第三方实验固件，只有 QEMU 模拟验证和本地回环测试，未验证实车安装、主题传输、重启或真实存储容量。尤其 2.5.17 来自 M3 95C，无法确认与 MMAX2 110P 硬件兼容。** 两个入口都要求已认证的 1RDA 和 MMAX2 110P 方案。即使固件改名后从自选入口导入，也会按 SHA-256 核对并阻止导入 DIS。通过车型或文件校验不能保证实车兼容。无法确认硬件或恢复条件时请勿刷写。

商店版的 BMW iD6 R7 使用 RunMS RAW 原件，大小为 734,208 字节，SHA-256 为 `4423f51814ed35e168153b7ddaf696943da15788ed7dc702f45ec567e18dffcd`。请在主题市场重新选用并上传新版，已安装的旧槽位不会自动更新。Build 135 的动效固件能显示 R7 的普通底图，完整配色和底栏需要对应版本的 MKT2 RAW 动效固件。R7 文件提供主表和开机动画。启用这份 R7 后，Build 136 的商店固件还提供双圆表充电页（含关机充电）和配套设置外观。原有菜单项、按键功能和原车开机动画开关不变。切换到其他主题后恢复相应显示。行驶计时在 2.5.17 上根据原车分钟数据和仪表动画时钟估算秒数，离开主表后可能有偏差。电量不高于 10% 或电量、续航数据无效时保留原车底栏。

八槽版保留小窗开关，默认显示小窗，关闭会一并隐藏投屏时的车速、挡位和电量。仪表端的 MKT2 动效版能读取原始主题中的主表、开机和充电程序。原厂开机设置优先。除上述 R7 专用充电页外，主题缺少对应程序时沿用仪表默认画面。开机按底包帧数播放，充电画面保留原车提示区。原车菜单、导航和消息页仍由仪表处理。部分边缘可能被状态栏遮挡。最多八个槽位，单个主题上限 1 MiB，可用数量取决于仪表空间。两个测试包不提供文件系统剩余容量统计。商店发送校验后的 .ntm 原件，接收端处理实时数字、精灵和转场。单次测试不代表未来的同名修订或新主题也能运行。「外部主题」右键切换主题，左键回到内置界面。请只在可信网络手动开启接收，完成后关闭。版本回读不能区分同版本的八槽修改，需另看仪表有无「接收主题」入口。许可见 [Market8 说明](Resources/Market8/NOTICE-MiOSFlasher-MIT.txt)。

### 主题的使用范围

进入商店版「刷机 → 主题市场与上传 → 主题市场」，选择「社区投稿」即可浏览 [MiOS 社区投稿](https://ntm-theme-market.boos6.workers.dev/market/index.json)。可按主题名、作者或 ID 搜索。选「全部主题」还能看到 [MiOS 仓库主题](https://github.com/Boos4721/MiOSFlasher/tree/main/themes)和[精选参考主题](https://github.com/ampm801031-ux/ninebot-tft-miui-firmware/releases/tag/v1.7.0)。投稿和仓库目录分别缓存，下拉可刷新。某个来源暂时不可用时，保留其最近可用的目录。

打开市场后，App 自动预加载在线封面，精选主题可直接显示内置缩略图。「设置与日志 → 主题市场 → 清理封面缓存」只删除下载的封面，保留内置缩略图、主题文件和仪表槽位。

点「下载并校验」会检查文件大小、SHA-256、CRC32 和 NTM1 格式。可在「可离线使用」中预览已下载的主题和内置的 BMW iD6 R7 双指针主题、Pure Minimal。预览使用模拟数据，不能证明仪表能运行这个主题。作者及条款见主题详情、Resources/Market 和 Resources/ThemePreview。App 只读取社区市场，不向市场提交文件。浏览、下载、预览和选用主题都不会写入仪表。

**两份内置的八槽 TFT 固件只允许已认证的 MMAX2 110P（1RDA）写入。** 上传 .ntm 主题不限定车型，要求已认证的车辆配有兼容的八槽接收端。刷新主题槽位可查看 MKT1 或 MKT2 标识。Build 134 主表版、135 动效版和 136 RAW 动效版都返回 MKT2，单凭标识无法辨别。仅更新手机 App 不会改变仪表动效。新版 MKT2 支持本轮测试的 28 份主仪表原件，包括 Xiaomi OS、红瞳和赛罗。旧版 MKT1 可继续使用 BMW iD8 等已兼容的主题。旧版 Manual8 仅支持部分主题。若提示需要 MKT2，单独更新手机 App 无法升级仪表接收端。请停车挂 P 挡，在仪表「设置 → 接收主题」按右键，在 App 核对热点后确认上传。原厂固件或仅有小窗开关的固件无法接收主题。App 会根据接收端握手结果阻止已知不支持的主题。主题上传只更新槽位，不会刷入 TFT 固件。删除正在使用的槽位前请先切换主题。仪表不支持存储统计时只显示槽位用量，不估算剩余容量。

传输完成约 45 秒后，商店版会尝试读取原车对应板卡的版本。版本不明、自选文件、仅有转报值或读取失败时提示手动核实。版本一致也无法证明同版本的修改已生效。

## 目录结构

```
Sources/
  NinebotDebugApp.swift          入口
  AppModel.swift                 状态机、写入流程、升级确认、日志
  Protocol/
    Bytes.swift                  hex / 小端 / IAP 校验和 / SHA-256 / MD5
    NinebotTEA.swift             固件容器 TEA 变体（可离线解密 .bin 校验）
    NinebotEncryption2.swift     初帧掩码 + 流加密 + 4 字节 MAC
  BLE/
    VehicleBLEClient.swift       CoreBluetooth 客户端 + CBCentralManager/Peripheral 委托
    PairingKeyStore.swift        Keychain 配对密钥
  Model/
    VehicleModelCatalog.swift    车型表（按 SN 前四位）
    FirmwareCatalog.swift        内置固件清单 + SHA-256 白名单
  UI/
    RootView.swift               主界面
    ScanSheet.swift              扫描列表 + 免责声明
    Compat.swift                 iOS 15 导航与共享界面适配
    GlitchSplashView.swift       启动页
Resources/
  Firmware/*.fw                  DIS 基础固件
  Firmware/deltas.json           DIS 差异数据，按需还原后校验完整固件
  Firmware/*.bin                 TFT 原始加密固件，校验后按原始字节发送
  Assets.xcassets/AppIcon        1024 图标
project.yml                      XcodeGen 工程描述
.github/workflows/ios.yml        macOS 构建 + 产出未签名 IPA
```

## 一键出包（无需 Mac）

```bash
cd NinebotDebug-iOS
./publish.sh <你的 GitHub Token>
# 可选：./publish.sh <token> my-repo my-account
```

脚本会创建私有仓库、推送代码、手动触发 GitHub Actions 构建，再把
`NinebotDebug-unsigned.ipa` 下载到 `/var/minis/shared/`。
失败时会打印失败的步骤名和 run 链接。

Token 权限：
- Classic PAT：`repo` + `workflow`（要自动建库）
- Fine-grained：Contents 和 Actions 都需 `Read and write`，自动建库还需 Administration `Read and write`
- 用完立刻在 GitHub 撤销。脚本不会回显 token。

## 构建

本机需要 macOS + Xcode 15+（iOS 15 起支持）：

```bash
brew install xcodegen
xcodegen generate
open NinebotDebug.xcodeproj
# 在 Signing & Capabilities 里选择自己的 Team，然后 Run
```

也可在 GitHub 的「Actions → Build unsigned IPA」中点「Run workflow」手动构建。

- 产物：`Actions → Build unsigned IPA → Artifacts → NinebotDebug-unsigned-ipa`
- 得到 `NinebotDebug-unsigned.ipa`（**未签名**，不能直接双击安装）

### 装到 iPhone

未签名 IPA 需要用自己的 Apple ID 重签，任选其一：

| 工具 | 说明 |
| --- | --- |
| **Sideloadly**（Win/macOS） | 拖入 IPA，填 Apple ID，自动重签并安装（需要 iPhone 信任开发者证书） |
| **AltStore / SideStore** | 在手机上自签，免费账号 7 天需续签，最多 3 个 App |
| **ESign / 轻松签** | 手机上导入 IPA + 证书直接签 |
| **Xcode 直接 Run** | 有线连接，选自己的 Team，最省事 |

免费 Apple ID 的限制：签名 7 天过期、最多 3 个自签 App、无法使用需要付费账号的 entitlement。
TFT 的 Wi-Fi 写入先核对当前热点名称。Access WiFi Information 权限由签名提供，自动加入还需要 Hotspot Configuration。使用时请允许访问本地网络。
自动加入失败时，在 iPhone「设置 → 无线局域网」连接页面显示的仪表热点，再回 App 点「已连接，检查热点」。
若 iOS 未提供热点名称，请检查重签后的 Access WiFi Information 权限及精确位置授权。手动连接时可在系统设置里核对热点名称，并在 App 中明确确认。若系统返回的名称为空字符串或与仪表不一致，App 会停止操作。

打包命令（CI 里同样执行）：

```bash
xcodebuild -project NinebotDebug.xcodeproj -scheme NinebotDebug \
  -configuration Release -sdk iphoneos -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build
mkdir -p Payload && cp -R build/Build/Products/Release-iphoneos/NinebotDebug.app Payload/
zip -qry NinebotDebug-unsigned.ipa Payload
```

## 与 Android 版的差异

| 项目 | Android | iOS 移植 |
| --- | --- | --- |
| 扫描过滤 | `ScanRecord` 设备名 + 服务/厂商 ID | 广播 Local Name（缺失时退回 `peripheral.name`），NBNavi 忽略 |
| 设备标识 | MAC 地址 | `CBPeripheral.identifier`（iOS 不暴露 MAC） |
| 配对密钥 | SharedPreferences + Android Keystore AES-GCM | Keychain（`WhenUnlockedThisDeviceOnly`），系统层加密 |
| 写特征 | 优先 WRITE_NO_RESPONSE，250 ms 回调节流 | 优先 `.withoutResponse`，用 `canSendWriteWithoutResponse` + `peripheralIsReady` 背压 |
| DIS 分包 | F90M 共用方案固定 128 字节，其余按 MTU 选择 224 或 128 字节 | F90M 共用方案固定 128 字节，其余按蓝牙写入能力选择 224 或 128 字节 |
| 认证 | 每次操作前 `precomm()` | 连接后自动 `precomm()`，登录/配对复用已读身份 |
| 扫描结束 | 常规扫描约 8 秒，仅有一个候选时自动连接 | 约 12 秒后显示列表，由用户选车，也可直接重连上次车辆 |
| 固件校验 | 大小 + SHA-256 常量 | 同样校验，失败直接拒绝写入 |
| 灯条 | 自定义色轮 | 系统 ColorPicker（相同 142/157 索引与 4 字节 RGBW） |
| 免责声明 | 启动弹窗 | 全屏声明，必须勾选 |

已实现：Encryption2 认证、临时配对、DIS IAP（原厂/显示解锁/时间电压 V1·V2）、
TFT IAP、自定义固件导入、断点续传（TFT 协议返回 resumeIndex 时）、status=5 重传、IAP RESET。
未实现：上游的启动图/全屏动画自定义包（上游本身也已移除）。

### 固件选择与写入

> [!WARNING]
> **FZ110 使用 F90M／老款 FZMix 的 DIS v2.5.11 尚未经过实车验证。** 自动匹配或手动选中方案、通过蓝牙认证和文件校验都不能证明兼容。请先核实原车仪表板号、硬件版本与固件适用范围。无法确认时请勿跨车型刷写。刷错可能导致仪表无法启动、显示异常或车辆无法正常使用。

读取车辆身份后，App 根据序列号前四位自动选择已知车型的方案。认证前后都能手动切换型号。遇到共用前缀、未收录车型或识别结果与手选方案不一致时，请先核对仪表板型号、固件版本和文件来源。文件哈希一致只能证明内容相同，不能确认车辆兼容性。

写入任何固件前，App 会通过已认证的车辆蓝牙连接读取主电池电量。电量不高于 10% 或无法读取有效电量时，App 会弹窗并阻止写入。电池档位写入与恢复、诊断寄存器写入也使用这一门槛。

MMAX2 110P 的「恢复 TFT 原厂」使用九号 OTA 的 v2.6.2 原包（`0262.bin`，3,971,000 字节）。推送车型由提供者确认为 `1RDA`。从自定义 TFT 入口选择同一文件时，App 按完整 SHA-256 识别，改名不影响识别。两种入口均要求选择 MMAX2 110P 方案并认证 `1RDA` 车辆。请先核对彩屏硬件和固件版本，尚未验证实车刷写。原有两份基于 M3 95C 的参考包归在 v2.5.17 分组。

展开「TFT v2.6.2」可分别查看原厂包和投屏小窗开关版。小窗开关版基于 0262.bin 修改，属于第三方固件。自选文件即使改名也按完整 SHA-256 识别，沿用相同的 1RDA 认证、车型、电量和确认要求。停车后在仪表「设置 → 投屏小窗」用左键关闭、右键开启。无已保存设置时默认开启。关闭后，全屏投屏时不再显示小窗内的车速、挡位和电量。小窗显示和重启记忆仅在 QEMU 中验证，尚未验证实车刷写及手机投屏。

TFT 写入默认通过 Wi-Fi。App 在蓝牙认证后读取仪表热点信息，通过 TCP 传输固件。可先在 TFT 区域单独检查 TCP 连通性。检查时不发送固件，写入时会重新核对热点。
在 TFT 区域可以手动选择蓝牙。热点或 TCP 连接在写入开始前失败时，可在提示中选择「改用蓝牙」，并重新确认写入。
点 TFT Wi-Fi 写入或继续上次写入后，App 会先请求加入仪表热点。若 iOS 弹出「取消／加入」，点「加入」。已核对当前热点时，App 会跳过重复加入。
热点核对通过后，检查「确认升级」中的车型、固件和热点，再点「确认升级」。在加入或确认时取消都不会发送固件。发送前还会复查车辆、热点及电量。请保持 App 在前台、蓝牙在线且已认证。DIS 和蓝牙 TFT 保留原有的两次应用内确认。

刷写 DIS 和 TFT 时，App 会暂时阻止自动锁屏，涵盖内置固件、自选文件和原厂恢复。Wi-Fi 写入从连接热点开始保持亮屏，蓝牙写入在二次确认后开始。任务结束、取消或报错后恢复原设置。请勿手动锁屏或切换到后台。

如果自动加入失败，打开系统「设置 → 无线局域网」，连上本页显示的仪表热点。核对带勾的名称后，返回 App 点「已连接，检查热点」。只有 iOS 未提供热点名称时，才会出现「我已在设置里核对热点，继续」。确认只对本次操作生效。系统返回空字符串或名称不匹配时仍会停止。选错热点可能将固件发送到其他仪表，无法核实请取消。
仪表对乱序的包会连发重传请求，客户端在读完这批回执后再重发。手动运行 GitHub Actions 构建时会先跑模拟仪表测试。
PR 作者曾用相同传输状态机的私有版本在 MMAX2 110P 上完成一次 Wi-Fi 写入。
同一台 MMAX2 110P 随后用 Sideloadly 和免费 Apple ID 重签测试 Build 94。iOS 未提供当前 Wi-Fi 名称，写入在发送前停止。该车的原厂 TFT v2.5.15 还曾以 `status=11` 拒绝蓝牙写入。
Build 113 至 120 仅接受系统核对。Build 121 恢复了 Build 111 的手动确认选项。
[PR #7 实车记录](https://github.com/huajiaoshu520/NinebotDebug-iOS/pull/7) · [PR #9 复测记录](https://github.com/huajiaoshu520/NinebotDebug-iOS/pull/9) · [安卓版 Wi-Fi OTA 实现](https://github.com/EVWD1337/NinebotDebug/pull/90)

## 协议速查（与代码常量一致）

```
服务  Nordic  6E400001-B5A3-F393-E0A9-E50E24DCCA9E
      Ninebot 6E400001-0000-0000-006E-696E65626F74
TX    6E400002-...   RX 6E400003-...

明文帧  5A A5 <len> 3E <board> <cmd> <index> <data…>
         wire = 明文 + MAC(4) + counter(2) = len + 13

board   0x01 = DIS，0x23 = TFT
cmd     7 IAP BEGIN / 8 IAP WRITE / 9 IAP CRC / 10 IAP RESET / 3 WRITE_NR
IAP CRC = ~sum(bytes)（逐字节求和取反，不是 CRC32）
分片    DIS/TFT 均 128 字节；TFT 非应答包间隔 10 ms
初帧    5A A5 00 3E 04 5B 00 → 返回 [6]=savedKey，[7..22]=auth，[23..36]=SN
配对    0x5D 认证帧 ×3（510 ms 间隔）→ 0x5C 携带 32 B secret → 车辆按键确认
```

## 固件哈希（内置资源）

| 文件 | SHA-256（前 16 位） |
| --- | --- |
| DIS_WMDLB25FKA0960_v601_blueEncrypt.bin | 7b1fe3e991e46bd1 |
| DIS_WMDLB25FKA0960_v601_speed.bin | 896707acff852ba2 |
| DIS_..._time_voltage_v1_blueEncrypt.bin | 406b2d3bc67ca731 |
| DIS_..._time_voltage_v2_index33_blueEncrypt.bin | 9374be930b5c1762 |
| DIS_..._display_full_v4_time_voltage_v1_blueEncrypt.bin | aa3f4c55aab061a9 |
| DIS_..._display_full_v4_time_voltage_v2_index33_blueEncrypt.bin | eefcb3c7a4a13f29 |
| MZ3_30_original.bin / _speed.bin | 05ce8df3… / 120cae28… |
| MMAX2_110P_stock.bin / _speed.bin | 412b037f… / 0e463517… |
| MMAX2_110P_TFT_v2.6.2_stock.bin | 3074f01c5d607b38 |
| MMAX2_110P_TFT_v2.6.2_card_toggle.bin | 7a0f2a6cf3da34f9 |
| MZMIX25_stock.bin / _speed.bin | 10c06f9f… / c0023c8f… |
| TFT_Z019CYX25E8C8297_v341_blueEncrypt.bin | 6610f143cc2c11b0 |

内置固件须通过大小与 SHA-256 校验才能写入，完整哈希见 `Sources/Model/FirmwareCatalog.swift`。
自定义 DIS 和 TFT 按文件原始字节导入，显示已知固件名称。自定义 TFT 会拒绝安卓上游已撤下的三份开机动画固件。

## 已知限制

- 没有在真车上验证过：协议按 Java 源码逐行移植，密码学部分已用 13 个真实固件
  离线验证（TEA 解密 + 校验和全部通过），但 BLE 时序只能在实车上确认。
- iOS 提供后台蓝牙连接恢复，恢复后需重新读取车辆身份并认证。刷写中断后不会自动续传，写入时请保持 App 在前台。
- 首次扫描需要授予蓝牙权限；若拒绝，需到 设置 › 隐私 › 蓝牙 手动打开。
- 免费签名 7 天到期后需重新安装（数据会保留在 Keychain，重装后通常仍在）。

## 许可

应用源代码沿用上游 MIT License。Ninebot 名称、协议与固件归其权利人所有，
固件仅随源码分发、用于自有设备恢复，请勿再分发。


## iOS 2.7.1 同步内容

- 收录 F2z 110 v865 的原厂、显示解锁与 MZ2024 兼容救砖三个 DIS 资源。三份固件均按 Android 上游公告的 SHA-256 校验。车型识别和写入条件见 2.8.2 的说明。
- DIS 和 TFT 写入分包时按实际传输速率估算剩余时间。最终校验与重启时间不计入估算。
- F2z TFT 原厂 v342 从上游发布的 Android 2.7.1.a APK 提取。APK 和固件均已按上游公布的 SHA-256 校验。iOS 实车刷写仍待验证。

[Android 上游 2.7.1 发布说明](https://github.com/EVWD1337/NinebotDebug/blob/69d7062/RELEASE_NOTES_v2.7.1.md)

## iOS 2.7.9 同步内容

F2z 110 Max DIS v2401 的原厂和显示解锁包已加入校验和差异查看。F2z 110 v865 的 DIS、救砖包和 TFT v342 仍列在 F2z 110 方案。

## iOS 2.8.2（Build 76）同步内容

- FZ330（`36DC`）增加原厂 TFT v2.5.15 恢复入口。载荷与现有 MZ3 30 原厂 TFT v607 相同，写入前核对 SHA-256。FZ330 尚未实车刷写验证。
- 序列号前缀 `0KDK` 自动选择 F2z 110 Max DIS v2401。F2z 110 的临时 TFT v342 仍保留在原方案，已识别的 Max 车辆会拒绝该方案的内置 DIS 和 TFT 写入。v865 救砖写入待确认适用车型的序列号前缀后再开放。

## iOS 2.8.2（Build 77）同步内容

- 接入 iOS 后台蓝牙状态恢复。系统交回连接时，App 按上次选择的车辆核对 UUID，恢复通知通道后重新读取身份，仍由用户发起 Encryption2 认证。
- 切换或断开车辆时清理旧连接的请求，过滤旧设备的 GATT 回调和已失效的身份读取结果。后台恢复和刷写尚未在真车验证。

## iOS 2.8.2（Build 78）同步内容

- 认证前可浏览所选车型的固件清单并离线校验，也可查看适用的 TFT、灯光和诊断入口。
- 车辆读取、灯效发送和固件写入仍需认证。MZ3 速度显示操作继续核对已连接车辆的序列号。

## iOS 2.8.5（Build 89）同步内容

- 同步 Android 2.8.5 的 Encryption2 配对过渡处理及 DIS 224 字节分包。配对应答仍须通过 MAC 校验，写入开始时根据连接能力选择分包大小。
- `0WDA` 自动选择 MZMIX2024。`2PDD` 自动选择 MZ MIX 25。MZMIX2024 增加 v12 固件的即时表显设置与功率实时读取，仍可手动读取快照。
- 新增 MZMAX2025、NZMIX、F90M／老款 FZMix 手选方案。MZMAX2025 的 `2PDA` 也可能识别为 MMAX2，需手动确认车型。NZMIX v3.18 原厂包可核对哈希，写入格式尚未通过校验。F90M 方案没有原厂恢复包。
- MMAX2 110P 参考 TFT v2.5.17 两份固件仍内置。MMAX2 的 TFT Wi-Fi 写入、此次新增方案及配对和 DIS 加速改动均待实车验证。

## iOS 2.8.5（Build 91）同步内容

- 自定义 DIS/TFT 支持非 8 字节对齐的文件，按哈希匹配已知固件。已认证车辆只能写入匹配的内置方案。未识别车型仍可导入自定义文件。
- TFT 热点自动连接失败时，可以在系统设置中手动加入仪表热点，回到 App 核对 Wi-Fi 名称后再确认写入。核对名称仍需要 Apple 的 Wi-Fi 读取权限，手动加入时可按需授权精确位置。固件传输结束后提示等待仪表重启。
- 灯效写入前读取当前设置，只合并修改过的灯区。灯效、峰值设置和峰值清零操作均核对仪表回执。

## iOS 2.8.7（Build 93）同步内容

- 同步 [Android v2.8.7](https://github.com/EVWD1337/NinebotDebug/releases/tag/v2.8.7) 的 MMAX110 Mk2（`2VDA`）车型方案。读取车辆身份后自动选择该方案，完成认证后可恢复内置的原厂 DIS。
- 原厂 DIS 由上游用户提供，原始 BIN 已按上游公布的 SHA-256 校验，实车写入待验证。该方案仅提供 DIS 原厂恢复。

## iOS 2.8.8（Build 95）同步内容

- 为 MZMIX2024（`0WDA`）的 DIS v601 新增灯效固件 v13。单色功率触发时，行车灯标记使用已选主色。原始 BIN 按 [Android v2.8.8](https://github.com/EVWD1337/NinebotDebug/releases/tag/v2.8.8) 公布的 SHA-256 校验，iOS 实车写入待验证。

## iOS 2.8.10（Build 97）同步内容

- 同步 Android v2.8.10 收录的两份用户提供的原厂恢复固件。NZMIX DIS 改用 V1.3.14，F90M／老款 FZMix 新增 DIS V2.5.11。两份文件的 SHA-256 和封装均通过校验。[上游发布说明](https://github.com/EVWD1337/NinebotDebug/releases/tag/v2.8.10)
- 两款车的固件可在认证前浏览和校验。内置写入需等待核对各自的车辆序列号前缀，实车写入待验证。

## iOS 2.9.0（Build 98）同步内容

- MZMIX2024（`0WDA`）新增 DIS v601 灯效固件 v14，由老杨不喝汤提供。上游新增仪表灯效设置，写入继续核对认证后的车型并要求二次确认。
- NZMIX 固件清单新增无糖红茶提供的「待机粉色呼吸加速爆闪」，可浏览和校验。两份原始 BIN 均已按上游公布的 SHA-256 校验，实车写入待验证。[Android v2.9.0](https://github.com/EVWD1337/NinebotDebug/releases/tag/v2.9.0)

## iOS 2.9.0（Build 103）

本次发布包含 Build 102 的手选修复。参考 [Android 版](https://github.com/EVWD1337/NinebotDebug/tree/448d1403b7db9e2cfddd25fcf443dd2b279a5953) 和 [Jun28-CncU iOS 版](https://github.com/Jun28-CncU/NinebotDebug-iOS/tree/8b83eb3f9c831e2f6dc7a5ac0db9ae57a7cb4f5a) 同步了以下六项功能。

- TFT Wi-Fi 连通性检查和写入共用首次连接逻辑。最多尝试 3 次，单次超时 8 秒，间隔 400 毫秒。取消、权限被拒绝或已经连通后均不会自动重新发起刷写。
- 认证后每 60 秒在空闲时发起一次蓝牙只读保活。MZMIX2024 认证后自动检测灯效协议。切换车辆、断开连接或重新认证会结束旧任务。
- 新增电池容量设置。支持 48、60、72 V 档位，先读取再选择，写入后回读核对。可恢复本次连接首次写入前的档位，断开后备份清除。N 开头的序列号仅可读。请按电池铭牌选择，设置不符会影响电量和续航显示。
- 调试台支持十六进制寄存器读取和单寄存器写入。写入需单独确认，电池档位须通过专用页面设置。调试台不接受认证或固件传输命令。请勿尝试用途不明的寄存器。
- MZMIX2024（`0WDA`）固件传输校验完成并请求重启后，在 App 本次运行期间，同一车辆重新连接并认证时检查 F7。仅在仪表回应支持且未开启时，自动开启一次表显修复并回读，可手动恢复。
- 运行日志及复制内容遮盖车辆序列号、广播名、认证参数等敏感信息。调试台单独显示原始回应，分享截图前请自行检查。

### 随 Build 103 发布的固件选择修复

- 常规内置 DIS 和 TFT 支持认证后手动选择。F90M／老款 FZMix 的 DIS v2.5.11 可选原厂和第三方包，尚未验证 FZ110 兼容性。NZMIX 补齐「待机粉色呼吸加速爆闪」写入入口。
- 写入需通过协议自检和两次确认。第二次确认再次显示固件名称。换车、切换方案或发起新写入请求后，旧确认失效。沿用 Build 101 的车辆电量保护。
- 内置专用包保留车型检查。MMAX2 参考 TFT 仅开放给 1RDA，MZMIX2024 灯效和功率面板仅开放给 0WDA，MZ3 专用包仅开放给 4LDA 和 4LDB。0KDK 仍按 F2z 110 Max 识别，不能写入普通版 v865 或临时 TFT v342。F2z 救砖包仍只供校验。
- 本次未改变固件内容，未做实车写入测试。

## iOS 2.9.0（Build 104）

- 跟随 [Android 2.9.0 Build 84](https://github.com/EVWD1337/NinebotDebug/releases/tag/v2.9.0-build84) 和 [iOS 移植版](https://github.com/Jun28-CncU/NinebotDebug-iOS/commit/f7a2f735c352428c70b229bbc2cd7620e9144daf) 回退 NZMIX 第三方 DIS 固件。用「加速紫色爆闪解25」替换「待机粉色呼吸加速爆闪」，更新选择页和写入确认提示。NZMIX 原厂 V1.3.14 和 displayv4 保持不变。
- 第三方文件 `NZMIX_DIS_ThirdParty_PurpleStrobe.bin` 为 102,408 字节，SHA-256 为 `6066979f355701cf663248c2269c828cb62013d2e1369154fe588c48b19c8747`。此包可能改变限速相关设置。请先核对车型、DIS 板及版本，遵守当地规定。未做实车验证。
- 更新 App 不会自动写入车辆。TFT Wi-Fi 传输逻辑沿用 Build 103。

## iOS 2.9.0（Build 105）

- TFT Wi-Fi 写入采用 [Android 2.9.0 Build 84](https://github.com/EVWD1337/NinebotDebug/blob/aeedf1f20a0c754509285d761284ab8f898a24c3/app/src/main/java/com/reawork/tftpatcher/TftWifiOtaClient.java#L200-L243) 的成功应答规则。收到来源、命令和校验和有效的 WRITE 成功应答（`status=0`）后推进本批。仪表返回的序号不再决定成功与否，也不能让客户端跳过尚未发送的数据。第一次遇到不同序号时记录在运行日志中。
- 仍按 `status=5` 指示的位置重发，最多 5 轮。已经收到的重传请求优先于迟到的成功应答。写入期间单次读取最多等 10 秒，整批保留 20 秒上限。未收到有效应答或连接断开时停止，不自动重启写入。末包按剩余长度发送。
- 自动加入新热点后等 350 毫秒并复核热点。系统进入等待状态时允许恢复，用户取消和连接失败仍会终止。校验前清理重复应答，必须单独收到仪表校验成功的应答才发送重启请求。
- 仅完成模拟器和本机 TCP 回环测试。未做实车验证。

## iOS 2.9.0（Build 106）

- 7 份内置 TFT 改用原始加密 BIN。蓝牙和 Wi-Fi 写入前都要核对文件大小与 SHA-256，校验通过后直接分包发送。缺少 BIN 或校验失败时会停止写入。
- 自选 TFT 继续按文件原始字节发送。DIS 的资源格式、车型限制、电量检查与二次确认保持不变。
- 本次调整只改变固件的保存和加载方式。发给仪表的字节与 Build 105 一致。没有收到应答时仍会超时停止，实车写入及兼容性待验证。

## iOS 2.9.0（Build 107）

- 同步 [iOS 上游的固件来源标注](https://github.com/Jun28-CncU/NinebotDebug-iOS/commit/c13822cf6a3db3fd068e29d7078b379227079e16)。固件列表、写入提示和免责声明统一使用「第三方用户上传」。F90M 原厂恢复包保留「用户提供」的来源说明，NZMIX 和 MZMAX2025 继续显示提供者及实车验证状态。
- 本次只调整来源分类和文案。42 份固件、车型检查、电量限制和传输流程与 Build 106 一致。未做实车验证。

## iOS 2.9.0（Build 112）

- 常规版的车辆电量门槛从 30% 降至 10%。10% 及以下或读数无效时禁止写入，11% 起可通过电量检查。
- DIS 和 TFT 固件、车型检查、二次确认和传输流程与 Build 107 一致。未做实车验证。请在电量充足、供电稳定时操作。

## iOS 2.9.1（Build 113）

- 同步 [Android v2.9.1](https://github.com/EVWD1337/NinebotDebug/releases/tag/v2.9.1) 和 [iOS v2.9.1.189](https://github.com/Jun28-CncU/NinebotDebug-iOS/releases/tag/v2.9.1.189)。最低系统版本调整为 iOS 15，更新启动页、扫描和日志分享，保留首页 GitHub 更新提醒。
- 新增 VZ MIX DIS v3.2.7 和 MZ1 30 DIS v2.0.4，每款均含原厂和第三方版本。两款均需手动选型，请先核对车辆和板型。
- MZMIX2024 的车辆设置菜单需要 DIS v601 v14 TFT R4 与 TFT v341 实用版 v19.4 配套。仅当写入前已确认表显修复开启，且同一车辆重新连接并认证时，才尝试恢复该设置。写入或恢复油门设置前需先读取当前值。
- 39 份 DIS 中有 17 份按差异存储，加载时还原并校验。7 份 TFT 保留原始加密 BIN，包括 F2z 110 TFT v342 和两份 MMAX2 110P 参考包。
- TFT 自动加入热点后，系统返回的名称匹配即连接 TCP，取消额外的 350 毫秒等待。发送前仍会复查。读不到名称或名称不符时停止。写入应答的单次读取和整批等待上限均为 20 秒。
- 保留 10% 电量保护和写入二次确认。两份 MMAX2 110P TFT v2.5.17 参考包基于 M3 95C，限已认证的 1RDA 车辆。本版未做实车验证，无法确认兼容性时请勿写入。

## iOS 2.9.1（Build 114）

- 同步 [iOS 上游的日志更新](https://github.com/Jun28-CncU/NinebotDebug-iOS/commit/1bdcb31f211d030bb48ff3d11708ddd4b178b9de)。重新打开 App 后，在「运行日志」中可切换到「上次日志」。每次最多保留最近 2,000 行，两个页面各自支持复制、分享和清空。
- 日志沿用现有脱敏规则，保存在本机，不随设备备份。分享前请自行核对内容。应用意外退出时，最后几行可能来不及保存。
- MZMIX2024 DIS v601 v14 TFT R4 改为按差异存储。39 份 DIS 中有 18 份在加载时还原并校验，固件内容未变。7 份 TFT 均保留原始加密 BIN。
- 保留 10% 电量保护、车型检查和写入二次确认。MMAX2 110P 的两份 TFT v2.5.17 参考包仍基于 M3 95C，仅限已认证的 1RDA 车辆。本版未做实车验证，兼容性待确认。

## iOS 2.9.1（Build 115）

- 同步 [iOS 上游的自定义固件容器校验](https://github.com/Jun28-CncU/NinebotDebug-iOS/commit/0e820612b5c76814f25146ddc7ef1a91013959f9)。导入自选 DIS 或 TFT 时，对长度为 8 字节倍数的文件验证九号 TEA 容器校验和，失败就拒绝导入并清除该入口的旧选择。校验仅用于检查完整性，发送的仍是原文件字节。
- 延续本项目对非 8 字节对齐文件的支持。这类文件也可能是截断的容器，导入和写入确认时会提示无法校验。请先与来源方核对完整文件的 SHA-256 和目标板型，无法确认时请勿写入。校验和通过不代表来源可信或车型兼容。
- 自选文件即使改名，若哈希与两份 MMAX2 110P TFT v2.5.17 参考包之一相同，也仅允许已认证的 1RDA 车辆通过 TFT 入口写入。参考包来自 M3 95C，MMAX2 110P 实车兼容性待验证。
- 保留现有 46 份内置固件、电量保护和二次确认。车辆电量不高于 10% 或读数无效时禁止写入。本版未做实车验证。

## iOS 2.9.1（Build 116）

- 同步 [Android 车型和分包更新](https://github.com/EVWD1337/NinebotDebug/commit/bc4841036d57fcc0d285bfa66ca0ebae2a3cd7de)。F90M 与 Fz110（N9DP）可自动选中「F90M / Fz110 / 老款 FZMix」。该方案复用 DIS v2.5.11，固定按 128 字节分包。Fz110 实车兼容性待验证。
- MZMIX2024 的 TFT v341 实用版 v19.4 已更换为上游同名新包。车辆设置菜单通讯仍需配套的 DIS v14 TFT R4。新 TFT 原始 BIN 的 SHA-256 为 `3fe2124b494fe8e9a001c9b6fc512995f04c1e97057f73c4704e0db46cd1bed0`。
- 同步 [电池档位更新](https://github.com/Jun28-CncU/NinebotDebug-iOS/commit/222c782)和[仪表版本读取](https://github.com/Jun28-CncU/NinebotDebug-iOS/commit/02aef326dd3fcd53db61d5c5ab04e970432e235c)。读取电量、容量、电压和计量模块、仪表、彩屏、中控版本。写入或恢复需勾选确认并等待 3 秒。只发送一次，最多回读 4 次。序列号以 N 开头或通信状态未验证时仅可读取档位。
- 写入中断后，同车认证可查看上次进度。继续前需核对固件并再次完成两次确认。自选 BIN 须与上次的 SHA-256 相同。TFT 断点以仪表应答为准，DIS 从第一包重传。两种导入入口均拦截已禁用的开机动画固件。
- Wi-Fi 和蓝牙传输 TFT 分包时可确认停止。进入校验后不再提供停止按钮。中断可能导致仪表无法使用，请保持供电，蓝牙停止后需重新连接并认证。
- 车辆电量不高于 10% 或读数无效时禁止写入。保留首页更新提示、F2z TFT v342 和两份基于 M3 95C 的 MMAX2 110P TFT v2.5.17 参考包，参考包仅限已认证的 1RDA 车辆。**本版未进行实车验证，固件校验通过不代表车型兼容。**

## iOS 2.9.1（Build 117）

- 同步 [Android 上游 #220](https://github.com/EVWD1337/NinebotDebug/pull/220)，新增 F2z 110 Max 灯效包生成器。选择「F2z 110 Max」后打开「制作 DIS 2401 灯效包」，可分别设置低 P 档灯和行车灯的颜色、常亮或呼吸模式、呼吸周期，也可关闭行车灯。预览仅示意颜色与周期。
- 「保持 2401 底包速度显示」按上游默认开启，关闭后恢复 25 km/h 显示限制。此选项涉及仪表车速显示，使用前请核对设置。
- 支持离线生成、保存 BIN 和填入「自定义 DIS」。填入后不会自动刷写。写入仅限已认证的 `0KDK` 车辆和 F2z 110 Max 方案。重新导入时按内容识别改名的灯效包，拒绝误选到 TFT 入口的灯效包和未经生成的原始底包。
- 感谢春知寒整理提供版本六底包。已核对上游 [底包清单](https://github.com/EVWD1337/NinebotDebug/blob/130adfb8405bff5cb3e8e331252f4bf72f503a00/app/src/main/assets/README.md)。底包为 430,156 字节，SHA-256 为 `eee3fe2abb4b8f6d9bfd48ee614c2651f0749c97040eb074fe95f327917fedaa`。

> **仅适用 F2z 110 Max 的 DIS 2401 半彩屏。** 车型前缀不能确认屏幕和固件版本，请自行逐项核对。F2z 110 v865、其他车型及其他屏幕版本不适用。未进行实车验证，写错可能导致仪表无法启动，请事先备好匹配的原厂恢复包。

保留写入二次确认。车辆电量不高于 10% 或无法读取有效电量时禁止写入。原有 F2z 110 临时 TFT v342 仍在原方案中。MMAX2 110P 的两份 TFT v2.5.17 参考包基于 M3 95C，仅限已认证的 `1RDA` 车辆，实车兼容性待验证。

## iOS 2.9.1（Build 118）

- 同步 [iOS 上游的三套第三方 TFT 主题](https://github.com/Jun28-CncU/NinebotDebug-iOS/commit/7f2d1ba49fcb22cb5fbb042a3fff83a268ae8e5b)。选择 MZMIX2024 方案后，可在 TFT 写入区找到「初号机 · 二级菜单 18」「明日香 R4（含菜单）」和「赤刃（含菜单）」。
- 三份主题均按上游清单核对大小与 SHA-256，随包保留原始加密 BIN。自选同一文件时，即使改了文件名，也会核对车型和方案，并禁止从 DIS 入口写入。
- 保留二次确认和电量保护。车辆电量不高于 10% 或无法读取有效电量时禁止写入。

> **仅限已认证的 MZMIX2024（`0WDA`）和匹配的 TFT v341。** 车型前缀无法确认屏幕型号与固件版本，请在写入前自行核对并备好对应的原厂恢复包。三套主题均未做实车验证，固件不匹配或写入中断可能导致仪表无法启动。

保留首页更新提醒和 F2z 110 临时 TFT v342。MMAX2 110P 的两份 TFT v2.5.17 参考包基于 M3 95C，仅限已认证的 `1RDA` 车辆，实车兼容性待验证。

## iOS 2.9.1（Build 123）

- 跟随 [Jun28-CncU 的 iOS 版](https://github.com/Jun28-CncU/NinebotDebug-iOS/commit/1ba45e91ae433f102925b2ef67b960f3d84cb355) 移除主题工坊、预览、壁纸生成和专用模板。
- MZMIX2024 的 TFT v341 仍可选择初号机、明日香 R4 和赤刃。导入旧版生成的 BIN 仍会检查内容、车型和板卡。
- 沿用本地 Build 121 的热点核对方式。仅当系统无法提供 Wi-Fi 名称时可手动确认本次连接。系统明确返回其他热点或空名称时会停止操作。

车辆电量不高于 10% 或无法读取有效电量时禁止写入。实车兼容性未验证。写入前请核对车型、板卡和固件版本，并准备匹配的原厂恢复包。
