import AppKit
import DisplayAppCore
import InputConfiguration
import SwiftUI
import UniformTypeIdentifiers

struct SettingsRootView: View {
    @Environment(DisplayCoordinator.self) private var model
    @State private var selected: DisplayKey?
    @State private var resetTarget: DisplayKey?
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        TabView {
            HSplitView {
                List(selection: $selected) {
                    ForEach(displayKeys, id: \.self) { key in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(model.monitorTitle(for: key))
                                .foregroundStyle(connected(key) == nil ? .secondary : .primary)
                            Text(status(for: key)).font(.caption).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        .contextMenu {
                            Button("저장") {
                                let alias = model.appSettings.preferences(for: key).name
                                Task { await model.saveName(display: key, name: alias, original: alias) }
                            }.disabled(monitorActionsDisabled || model.isMonitorSaved(key))
                            Button("삭제", role: .destructive) { resetTarget = key }
                                .disabled(monitorActionsDisabled)
                        }
                        .tag(key)
                    }
                }.frame(minWidth: 142, idealWidth: 155, maxWidth: 195)
                ScrollView {
                    if let key = selected {
                        VStack(alignment: .leading, spacing: 14) {
                            HStack {
                                Text(model.monitorTitle(for: key)).font(.title2.weight(.semibold))
                                Spacer()
                                Button { Task { await model.refresh(queryInputs: false) } } label: { Label("새로고침", systemImage: "arrow.clockwise") }
                            }
                            VStack(alignment: .leading, spacing: 6) {
                                Text("모니터 식별 정보").font(.headline)
                                VStack(alignment: .leading, spacing: 5) {
                                    Text("UUID: \(key.uuid.uuidString)").textSelection(.enabled)
                                    Text("제조사: \(String(key.vendorID)) · 제품: \(String(key.productID))")
                                    (connected(key) == nil ? Text("현재 연결되지 않은 모니터입니다.") : Text("현재 외부 모니터로 연결되어 있습니다."))
                                }.font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                            }
                            MonitorNameView(display: key).id(key).disabled(model.readOnly)
                            Divider()
                            Button("입력 소스 관리…") { openWindow(value: key) }
                            Divider()
                            ProfileSettingsView(display: key).disabled(model.readOnly || model.adjusting)
                            if let error = model.errorMessage { Text(LocalizedStringKey(error)).foregroundStyle(.red).font(.caption) }
                        }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
                            .disabled(model.isSaving || model.isSwitching || model.isRefreshing)
                    } else { ContentUnavailableView("모니터를 선택해 주세요", systemImage: "display") }
                }.frame(minWidth: 365)
            }.tabItem { Label("모니터와 입력", systemImage: "display") }
            GeneralSettingsView().tabItem { Label("일반", systemImage: "gearshape") }
        }.frame(minWidth: 540, idealWidth: 600, maxWidth: .infinity, minHeight: 300, idealHeight: 405, maxHeight: .infinity)
            .background(SettingsDockPresence())
            .task { await model.refresh(queryInputs: false); chooseInitial() }
            .onChange(of: displayKeys) { _, _ in chooseInitial() }

            .alert("이 모니터의 저장 정보를 초기화할까요?", isPresented: Binding(
                get: { resetTarget != nil }, set: { if !$0 { resetTarget = nil } }), presenting: resetTarget) { key in
                Button("취소", role: .cancel) {}
                Button("삭제 및 초기화", role: .destructive) { Task { await model.resetMonitor(key) } }
            } message: { key in
                Text("‘\(model.monitorTitle(for: key))’의 저장 등록, 이름, 입력 목록과 확인 기록, 모드별 프로필 지정을 삭제합니다. 연결 중이면 기본 입력 목록으로 돌아갑니다.")
            }
    }
    private var monitorActionsDisabled: Bool {
        model.readOnly || model.isSaving || model.isRefreshing || model.isSwitching || model.adjusting
    }
    private var displayKeys: [DisplayKey] { model.monitorKeys }
    private func connected(_ key: DisplayKey) -> ConnectedDisplay? { model.displays.first { $0.key == key } }
    private func status(for key: DisplayKey) -> LocalizedStringKey {
        if connected(key) == nil { return "저장됨 · 비활성 (연결 안 됨)" }
        return model.isMonitorSaved(key) ? "연결됨 · 저장됨" : "연결됨"
    }
    private func chooseInitial() { if !displayKeys.contains(where: { $0 == selected }) { selected = model.selectedDisplay?.key ?? displayKeys.first } }
}

private struct MonitorNameView: View {
    @Environment(DisplayCoordinator.self) private var model
    let display: DisplayKey
    @State private var name = ""
    @State private var original = ""
    var body: some View {
        HStack {
            TextField("모니터 이름", text: $name)
            Button("이름 저장") {
                Task {
                    await model.saveName(display: display, name: name, original: original)
                    if model.errorMessage == nil { original = name }
                }
            }.disabled(original == name)
        }.onChange(of: model.appSettings.preferences(for: display).name, initial: true) { _, latest in
            if name == original { original = latest; name = latest }
        }
    }
}

private struct ProfileSettingsView: View {
    @Environment(DisplayCoordinator.self) private var model
    let display: DisplayKey
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("모드별 색상 프로필").font(.headline)
            Text("메뉴에서 모드를 선택하면 해당 모드의 ICC 프로필을 적용합니다.").font(.caption).foregroundStyle(.secondary)
            ForEach([true, false], id: \.self) { hdr in
                let prefs = model.appSettings.preferences(for: display)
                let profile = hdr ? prefs.hdrProfile : prefs.sdrProfile
                HStack {
                    Text(hdr ? "HDR" : "SDR").frame(width: 38, alignment: .leading)
                    (profile.map { Text(verbatim: $0.lastPathComponent) } ?? Text("지정 안 함")).lineLimit(1)
                    Spacer()
                    Button("선택…") {
                        let panel = NSOpenPanel()
                        panel.allowedContentTypes = ["icc", "icm"].compactMap { UTType(filenameExtension: $0) }
                        if panel.runModal() == .OK, let url = panel.url {
                            Task { await model.saveProfile(display: display, hdr: hdr, original: profile, url: url) }
                        }
                    }
                    if profile != nil {
                        Button("해제") { Task { await model.saveProfile(display: display, hdr: hdr, original: profile, url: nil) } }
                    }
                }
            }
        }
    }
}
