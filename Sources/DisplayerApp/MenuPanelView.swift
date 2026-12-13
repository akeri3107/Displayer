import AppKit
import DisplayAppCore
import SwiftUI

struct MenuPanelView: View {
    @Environment(DisplayCoordinator.self) private var model
    let openSettings: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if model.displays.count > 1 {
                Picker("모니터", selection: Binding(get: { model.selectedDisplayID ?? "" }, set: { model.selectDisplay($0) })) {
                    ForEach(model.displays) { Text(model.monitorTitle(for: $0)).tag($0.id) }
                }.labelsHidden().disabled(model.isSwitching || model.adjusting)
            } else {
                (model.selectedDisplay.map { Text(verbatim: model.monitorTitle(for: $0)) } ?? Text("외부 모니터 없음"))
                    .font(.headline).lineLimit(1)
            }
            if model.readOnly { Text("읽기 전용 점검 모드").font(.caption2).foregroundStyle(.secondary) }
            if model.selectedDisplay != nil {
                VStack(spacing: 2) {
                    HStack {
                        Text("밝기")
                        Spacer()
                        Text(model.sliderPercent.map { "\($0)%" } ?? "—").monospacedDigit()
                    }.padding(.horizontal, 2).font(.caption)
                    Slider(value: Binding(get: { Double(model.sliderPercent ?? 50) }, set: { value in
                        let percent = Int(value.rounded())
                        if model.sliderPercent != percent { model.slideBrightness(to: percent) }
                    }), in: 0...100).accessibilityLabel("밝기")
                        .padding(.horizontal, 1)
                        .disabled(controlsDisabled || (model.adjusting && !model.draggingBrightness))
                }
                HStack(spacing: 6) {
                    Text("SDR")
                    Spacer()
                    Toggle("HDR 모드", isOn: Binding(get: { model.hdrEnabled ?? false }, set: { hdr in
                        let prefs = model.selectedPreferences
                        Task { await model.adjust(.mode(hdr: hdr, profile: hdr ? prefs.hdrProfile : prefs.sdrProfile)) }
                    })).labelsHidden().toggleStyle(.switch).controlSize(.small)
                        .disabled(controlsDisabled || model.adjusting || model.draggingBrightness || model.hdrEnabled == nil)
                    Spacer()
                    Text("HDR")
                }.padding(.horizontal, 2).font(.caption).frame(maxWidth: .infinity)
                if model.switchDestinations.count > 6 {
                    ScrollView { inputRows }.frame(height: 154)
                } else {
                    inputRows
                }
            }
            HStack(spacing: 12) {
                Spacer()
                Button { Task { await model.refreshMenu() } } label: { Label("새로고침", systemImage: "arrow.clockwise") }
                    .help("새로고침").disabled(model.isSwitching || model.isRefreshing || model.adjusting)
                Button(action: openSettings) { Label("설정", systemImage: "gearshape") }.help("설정")
                Button { NSApplication.shared.terminate(nil) } label: { Label("종료", systemImage: "power") }.help("종료")
            }.labelStyle(.iconOnly).buttonStyle(.borderless).controlSize(.small)
        }.padding(10).frame(width: 228)
            .background(MenuVisibilityObserver { Task { await model.menuOpened() } })
    }
    private var inputRows: some View {
        let displayID = model.selectedDisplayID
        return VStack(alignment: .leading, spacing: 3) {
            ForEach(model.switchDestinations, id: \.id) { input in
                Button {
                    Task { @MainActor in
                        guard model.selectedDisplayID == displayID, model.switchDestinations.contains(input) else { return }
                        await model.selectInput(input.id)
                    }
                } label: {
                    Text(input.displayName).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                }.buttonStyle(.bordered)
            }
        }.disabled(controlsDisabled || model.adjusting || model.errorMessage != nil)
    }
    private var controlsDisabled: Bool {
        model.readOnly || model.isRefreshing || model.isSaving || model.isSwitching || model.selectedDisplay?.key == nil
    }
}

/// 실제 메뉴 창이 보일 때만 조회한다. 앱 시작·상태 변경 렌더링은 DDC를 호출하지 않는다.
private struct MenuVisibilityObserver: NSViewRepresentable {
    let opened: @MainActor () -> Void
    func makeNSView(context: Context) -> VisibilityView { let view = VisibilityView(); view.opened = opened; return view }
    func updateNSView(_ view: VisibilityView, context: Context) { view.opened = opened }
    final class VisibilityView: NSView {
        var opened: (@MainActor () -> Void)?
        private var observation: NSKeyValueObservation?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observation = window?.observe(\.isVisible, options: [.initial, .new]) { [weak self] _, _ in
                DispatchQueue.main.async { if self?.window?.isVisible == true { self?.opened?() } }
            }
        }
    }
}
