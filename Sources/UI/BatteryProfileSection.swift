import SwiftUI

struct BatteryProfileSection: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Section {
            if let session = model.vehicleSession {
                let state = model.batteryProfile
                let writable = BatteryProfileState.canWrite(session)
                if state.session == session, let current = state.current, let selected = state.selected {
                    LabeledContent("当前档位", value: current.label)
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
                    LabeledContent("写入前备份", value: backup.label)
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
                        Button("恢复") { model.requestBatteryProfileWrite(restore: true) }
                            .disabled(model.selfTestOK != true || state.target(for: session, restore: true) == nil)
                        Spacer()
                        Button("写入") { model.requestBatteryProfileWrite(restore: false) }
                            .fontWeight(.semibold)
                            .disabled(model.selfTestOK != true || state.target(for: session, restore: false) == nil)
                    }
                }
                .buttonStyle(.borderless)
            } else {
                Text("连接车辆并完成认证后可读取电池档位。").foregroundStyle(.secondary)
            }
        } header: {
            Text("电池容量")
        } footer: {
            if let session = model.vehicleSession {
                if !BatteryProfileState.canWrite(session) {
                    Text("该车辆仅支持读取电池档位。")
                } else if model.selfTestOK != true {
                    Text("协议自检通过后可写入或恢复。")
                } else {
                    Text("请按电池铭牌选择。写入和恢复时车辆电量须高于 \(FirmwareWriteBattery.cutoff)%。恢复使用本次连接首次写入前的档位，断开后备份清除。")
                }
            }
        }
        .disabled(!model.isOperationIdle)
    }
}
