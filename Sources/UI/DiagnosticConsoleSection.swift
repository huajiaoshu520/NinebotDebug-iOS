import SwiftUI

struct DiagnosticConsoleSection: View {
    @ObservedObject var model: AppModel
    @State private var hex = ""
    @State private var module: UInt8 = 0x10
    @State private var index = "00"

    var body: some View {
        Group {
            DisclosureGroup("调试台") {
                Group {
                    if #available(iOS 16.0, *) {
                        TextField("完整十六进制帧", text: $hex, axis: .vertical)
                            .font(.callout.monospaced()).lineLimit(1...4)
                    } else {
                        TextField("完整十六进制帧", text: $hex)
                            .font(.callout.monospaced())
                    }
                    Button("发送") { send { try DiagnosticFrame(hex: hex) } }
                        .disabled(hex.isEmpty)
                    Picker("模块", selection: $module) {
                        Text("01 仪表").tag(UInt8(1))
                        Text("10 计量").tag(UInt8(0x10))
                        Text("04 车机").tag(UInt8(4))
                    }
                    HStack {
                        Text("寄存器")
                        TextField("00–FF", text: $index)
                            .font(.body.monospaced()).multilineTextAlignment(.trailing)
                    }
                    Button("读取寄存器") { send { try DiagnosticFrame.read(module: module, index: index) } }
                }
                .autocorrectionDisabled()
                .textInputAutocapitalization(.characters)
                .disabled(!model.isOperationIdle || model.vehicleSession == nil || model.selfTestOK != true)
                if !model.diagnosticStatus.isEmpty {
                    Text(model.diagnosticStatus).font(.footnote).foregroundStyle(.secondary)
                }
                if !model.diagnosticReply.isEmpty {
                    Text("最近回应").font(.caption).foregroundStyle(.secondary)
                    Text(model.diagnosticReply).font(.footnote.monospaced()).textSelection(.enabled)
                }
                Text("仅供已认证车辆排查寄存器。写错可能导致车辆异常。回应可能含隐私信息，请勿公开分享。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func send(_ makeFrame: () throws -> DiagnosticFrame) {
        do {
            let frame = try makeFrame()
            hex = Hex.spaced(frame.bytes)
            model.requestDiagnostic(frame)
        } catch {
            model.diagnosticReply = ""
            model.diagnosticStatus = ""
            model.alert = AlertState(title: "未发送", message: error.localizedDescription)
        }
    }
}
