import AppKit
import DisplayAppCore
import ServiceManagement
import SwiftUI

struct GeneralSettingsView: View {
    @Environment(DisplayCoordinator.self) private var model
    @Bindable private var preferences = InterfacePreferences.shared
    @State private var loginStatus = SMAppService.mainApp.status
    @State private var updatingLogin = false
    @State private var loginError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            LabeledContent("언어") {
                Picker("언어", selection: $preferences.language) {
                    Text(verbatim: "English").tag(AppLanguage.english)
                    Text(verbatim: "한국어").tag(AppLanguage.korean)
                }.labelsHidden().fixedSize()
            }
            option("로그인 시 Displayer 열기", selection: Binding(
                get: { loginStatus == .enabled || loginStatus == .requiresApproval },
                set: changeLoginSetting
            )).disabled(model.readOnly || updatingLogin)
            if loginStatus == .requiresApproval {
                Button("시스템 설정에서 로그인 항목 승인…") { SMAppService.openSystemSettingsLoginItems() }
            }
            if let loginError { Text("로그인 항목을 변경하지 못했습니다. \(loginError)").font(.caption).foregroundStyle(.red) }
            option("외부 모니터가 없을 때 메뉴 막대 아이콘 숨기기", selection: Binding(
                get: { model.appSettings.hidesMenuWhenDisconnected },
                set: { value in Task { await model.setHideWithoutDisplay(value) } }
            )).disabled(model.readOnly || model.isSaving || model.isRefreshing || model.isSwitching)
            if let error = model.errorMessage { Text(LocalizedStringKey(error)).foregroundStyle(.red) }
            Spacer()
        }.padding(20).frame(maxWidth: .infinity, alignment: .leading)
            .onAppear { loginStatus = SMAppService.mainApp.status }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                loginStatus = SMAppService.mainApp.status
            }
    }

    private func option(_ title: LocalizedStringKey, selection: Binding<Bool>) -> some View {
        LabeledContent {
            Toggle(title, isOn: selection).labelsHidden().toggleStyle(.checkbox)
        } label: { Text(title) }
    }

    private func changeLoginSetting(_ enabled: Bool) {
        guard !model.readOnly, !updatingLogin else { return }
        updatingLogin = true
        loginError = nil
        Task {
            let service = SMAppService.mainApp
            do {
                if enabled { try service.register() }
                else { try await service.unregister() }
            } catch {
                loginError = error.localizedDescription
            }
            loginStatus = service.status
            updatingLogin = false
        }
    }
}
