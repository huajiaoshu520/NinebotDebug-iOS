import SwiftUI

struct SettingsTabView: View {
    @ObservedObject var model: AppModel
    let installedVersion: AppVersion?
    let activeUpdate: ReleaseUpdateBanner?

    var body: some View {
        CompatNavigationStack {
            Form {
                if let banner = activeUpdate {
                    Section { banner }
                }

                Section {
                    NavigationLink {
                        LogView(model: model)
                    } label: {
                        Label {
                            HStack {
                                Text("运行日志")
                                Spacer()
                                Text("\(model.logLines.count) 行")
                                    .foregroundStyle(.secondary)
                            }
                        } icon: {
                            IconTile(symbol: "text.alignleft", tint: .accentColor)
                        }
                    }

                    if let last = model.logLines.last {
                        Text(last)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                } header: {
                    Text("日志")
                }

                Section {
                    Picker("外观", selection: Binding(
                        get: { model.appearance },
                        set: { model.appearance = $0; model.persistAppearance() }
                    )) {
                        ForEach(AppearanceMode.allCases) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)

                    NavigationLink {
                        SavedKeysView(model: model)
                            .disabled(!model.isOperationIdle)
                    } label: {
                        Label {
                            HStack {
                                Text("已保存密钥")
                                Spacer()
                                Text("\(model.savedKeys.count)")
                                    .foregroundStyle(.secondary)
                            }
                        } icon: {
                            IconTile(symbol: "key.fill", tint: .orange)
                        }
                    }
                    .disabled(!model.isOperationIdle)
                } header: {
                    Text("外观与安全")
                }

                Section {
                    NavigationLink {
                        FirmwareHashView(model: model)
                    } label: {
                        Label {
                            Text("固件哈希")
                        } icon: {
                            IconTile(symbol: "number", tint: .secondary)
                        }
                    }

                    NavigationLink {
                        FirmwareDiffView(model: model)
                    } label: {
                        Label {
                            Text("固件对比")
                        } icon: {
                            IconTile(symbol: "arrow.left.arrow.right", tint: .secondary)
                        }
                    }

                    Button {
                        model.runSelfTest(force: true)
                    } label: {
                        Label {
                            HStack {
                                Text("协议自检")
                                Spacer()
                                if let ok = model.selfTestOK {
                                    Text(ok ? "通过" : "失败")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(ok ? .green : .red)
                                }
                            }
                        } icon: {
                            IconTile(symbol: "checkmark.seal", tint: model.selfTestOK == false ? .red : .green)
                        }
                    }
                    .disabled(!model.isOperationIdle)

                    if !model.selfTestLines.isEmpty {
                        VStack(alignment: .leading, spacing: 3) {
                            ForEach(model.selfTestLines.indices, id: \.self) { index in
                                Text(model.selfTestLines[index])
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                } header: {
                    Text("固件工具与校验")
                }

                Section {
                    LabeledRow("应用名称", value: RootView.appTitle)
                    LabeledRow("版本", value: installedVersion?.label ?? "未知")

                    NavigationLink {
                        DisclaimerDocumentView(colorScheme: model.appearance.colorScheme)
                    } label: {
                        Label {
                            Text("免责声明")
                        } icon: {
                            IconTile(symbol: "exclamationmark.shield.fill", tint: .gray)
                        }
                    }
                } header: {
                    Text("关于")
                } footer: {
                    Text("基于上游 Android 2.9.0 的 SwiftUI + CoreBluetooth 移植。固件写入有风险，请确认车型与固件包匹配。")
                }
            }
            .navigationTitle("设置与日志")
        }
    }
}

struct ReleaseUpdateBanner: View {
    let version: AppVersion
    let installedVersion: AppVersion?
    let url: URL
    let onDismissUpdate: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.down.circle.fill")
                .font(.title2)
                .foregroundStyle(Color.accentColor)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text("发现新版本 \(version.label)")
                    .font(.subheadline.weight(.semibold))
                if let installedVersion {
                    Text("当前 \(installedVersion.label)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Link("更新", destination: url)
                .font(.subheadline.weight(.semibold))
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .accessibilityHint("打开 GitHub 发布页")
            Button {
                onDismissUpdate()
            } label: {
                Image(systemName: "xmark")
                    .foregroundStyle(.secondary)
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("关闭此版本的更新提醒")
        }
    }
}
