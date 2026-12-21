import SwiftUI

struct BatteryProfileSection: View {
    @ObservedObject var model: AppModel
    @State private var confirmation: BatteryProfileConfirmation?

    var body: some View {
        DisclosureGroup("电池容量") {
            if let session = model.vehicleSession {
                let state = model.batteryProfile
                let writable = BatteryProfileState.canWrite(session)
                if state.session == session, let current = state.current, let selected = state.selected {
                    LabeledRow("当前档位", value: current.label)
                    readings(state)
                    if writable {
                        Picker("标称电压", selection: Binding(
                            get: { selected.voltage },
                            set: { model.batteryProfile.select(voltage: $0) }
                        )) {
                            ForEach(BfgProfile.voltages, id: \.self) { voltage in
                                Text("\(voltage) V").tag(voltage)
                            }
                        }
                        Picker("容量档", selection: Binding(
                            get: { selected.capacityMAh },
                            set: { model.batteryProfile.select(capacityMAh: $0) }
                        )) {
                            ForEach(BfgProfile.options(voltage: selected.voltage), id: \.raw) { profile in
                                Text(profile.capacityLabel).tag(profile.capacityMAh)
                            }
                        }
                    }
                } else if state.activity == nil {
                    Text("请先读取车辆当前档位。").foregroundStyle(.secondary)
                }
                if let backup = state.backup, state.session == session {
                    LabeledRow("写入前备份", value: backup.label)
                        .font(.footnote)
                }
                if let activity = state.activity {
                    HStack {
                        ProgressView()
                        Text(activity).font(.footnote)
                    }
                }
                HStack(spacing: 18) {
                    Button("读取") { model.readBatteryProfile() }
                    if writable {
                        Button("恢复") { confirmation = BatteryProfileConfirmation(state, session: session, restore: true) }
                            .disabled(model.selfTestOK != true || state.target(for: session, restore: true) == nil)
                        Spacer()
                        Button("写入") { confirmation = BatteryProfileConfirmation(state, session: session, restore: false) }
                            .font(.body.weight(.semibold))
                            .disabled(model.selfTestOK != true || state.target(for: session, restore: false) == nil)
                    }
                }
                .buttonStyle(.borderless)
            } else {
                Text("连接车辆并完成认证后可读取电池档位。").foregroundStyle(.secondary)
            }
            if let session = model.vehicleSession {
                if !BatteryProfileState.canWrite(session) {
                    Text("该车辆仅支持读取电池档位。")
                } else if model.batteryProfile.current != nil && model.batteryProfile.mode == .unknown {
                    Text("未能确认计量模块电量，已禁止写入和恢复。请重新读取。")
                        .foregroundStyle(.orange)
                } else if model.selfTestOK != true {
                    Text("协议自检通过后可写入或恢复。")
                } else {
                    Text("请按电池铭牌选择。写入和恢复时车辆电量须高于 \(FirmwareWriteBattery.cutoff)%。恢复使用本次连接首次写入前的档位，断开后备份清除。")
                }
            }
        }
        .disabled(!model.isOperationIdle)
        .sheet(item: $confirmation) { request in
            BatteryProfileConfirmSheet(request: request) {
                confirmation = nil
                model.confirmBatteryProfileWrite(request)
            }
        }
        .onChange(of: model.vehicleSession) { _ in confirmation = nil }
    }

    private func readings(_ state: BatteryProfileState) -> some View {
        let readings = state.readings
        let versions = [BfgRegister.dashVersion, .colorVersion, .centreVersion]
            .map { readings.version($0) }.joined(separator: " / ")
        return Group {
            LabeledRow("计量模块电量", value: readings.soc.map { "\($0)%" } ?? "未知")
            LabeledRow("计量模块容量", value: readings.values[.capacity].map { "\($0) mAh" } ?? "未知")
            LabeledRow("车辆电压", value: readings.values[.packVoltage].map { String(format: "%.2f V", Double($0) / 100) } ?? "未知")
            LabeledRow("计量模块版本", value: readings.version(.meterVersion))
            LabeledRow("仪表 / 彩屏 / 中控版本", value: versions)
            LabeledRow("通信模式", value: state.mode.rawValue)
            if state.mode == .compatible {
                Text("计量模块容量未返回或与档位不符，请核对电池铭牌。")
                    .foregroundStyle(.orange)
            }
        }
        .font(.footnote)
    }
}

private struct BatteryProfileConfirmSheet: View {
    let request: BatteryProfileConfirmation
    let confirm: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var checked = false
    @State private var remaining = BatteryProfileConfirmation.waitSeconds

    var body: some View {
        CompatNavigationStack {
            Form {
                Section {
                    LabeledRow("车辆", value: request.session.serial)
                    LabeledRow("当前档位", value: request.current.label)
                    LabeledRow("目标档位", value: request.target.label)
                    Text("设置不符会影响电量、续航和充电判断。只发送一次写入，最多回读四次。备份仅在本次连接内有效。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Section {
                    Toggle("我已核对电池铭牌，目标电压和容量与实际电池一致", isOn: $checked)
                    Button(role: .destructive, action: confirm) {
                        Text(remaining > 0 ? "请等待 \(remaining) 秒" : "确认\(request.action)")
                            .frame(maxWidth: .infinity)
                    }
                    .disabled(!checked || remaining > 0)
                }
            }
            .navigationTitle("\(request.action)电池档位")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
        .task {
            while remaining > 0 {
                do { try await Task.sleep(nanoseconds: 1_000_000_000) }
                catch { return }
                remaining -= 1
            }
        }
    }
}
