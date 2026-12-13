import DisplayAppCore
import InputConfiguration
import SwiftUI

struct InputManagementView: View {
    @Environment(DisplayCoordinator.self) private var model
    let key: DisplayKey
    @State private var original: [InputEntry] = []
    @State private var rows: [InputRowDraft] = []
    @State private var editor: InputRowDraft?
    @State private var deleting: UUID?
    private var stored: [InputEntry] { model.settings.inputs(for: key) ?? [] }
    private var changed: Bool { rows != original.map { InputRowDraft($0) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(model.monitorTitle(for: key)).font(.title2.bold())
            HStack {
                Text("입력 소스").font(.headline)
                Spacer()
                Button { editor = InputRowDraft() } label: { Label("입력 추가", systemImage: "plus") }
            }
            ScrollView {
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                    GridRow {
                        Text("값"); Text("LG ALT"); Text("설명"); Text("메뉴 표시"); Text("")
                    }.font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Divider()
                    ForEach($rows) { $row in
                        GridRow {
                            TextField("값", text: $row.code).frame(width: 58).monospacedDigit()
                            Toggle("LG ALT", isOn: $row.alt).labelsHidden().toggleStyle(.switch)
                            TextField("설명", text: $row.name).help(Text(LocalizedStringKey(evidence(for: row.id))))
                            Picker("메뉴 표시", selection: $row.placement) {
                                ForEach(InputMenuPlacement.allCases, id: \.self) { Text(LocalizedStringKey($0.label)).tag($0) }
                            }.labelsHidden().fixedSize()
                            Menu {
                                Button("편집") { editor = row }
                                Button("위로 이동") { move(row.id, by: -1) }.disabled(rows.first?.id == row.id)
                                Button("아래로 이동") { move(row.id, by: 1) }.disabled(rows.last?.id == row.id)
                                Button("삭제", role: .destructive) { deleting = row.id }
                            } label: { Image(systemName: "ellipsis") }.fixedSize()
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let error = model.errorMessage { Text(LocalizedStringKey(error)).foregroundStyle(.red) }
            if changed {
                HStack {
                    Spacer()
                    Button("취소") { reset() }
                    Button("저장") {
                        Task {
                            if await model.saveInputList(display: key, original: original, rows: rows) { reset() }
                        }
                    }.buttonStyle(.borderedProminent).disabled(!rows.allSatisfy(\.isValid))
                }
            }
        }.padding(24).frame(minWidth: 610, minHeight: 340)
            .disabled(model.readOnly || model.isSaving || model.isSwitching || model.isRefreshing)
            .background(SettingsDockPresence())
            .onAppear { if !changed { reset() } }
            .onChange(of: stored) { _, _ in if !changed { reset() } }
            .sheet(item: $editor) { draft in
                InputDetailsEditor(initial: draft, adding: !rows.contains { $0.id == draft.id }, evidence: evidence(for: draft.id)) { updated in
                    if let index = rows.firstIndex(where: { $0.id == updated.id }) { rows[index] = updated }
                    else { rows.append(updated) }
                }
            }
            .alert("입력을 삭제할까요?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                   presenting: deleting) { id in
                Button("삭제", role: .destructive) { rows.removeAll { $0.id == id } }
                Button("취소", role: .cancel) {}
            } message: { _ in Text("목록에서 제외한 뒤 저장하면 삭제됩니다.") }
    }

    private func reset() {
        original = stored
        rows = stored.map { InputRowDraft($0) }
    }
    private func move(_ id: UUID, by offset: Int) {
        guard let index = rows.firstIndex(where: { $0.id == id }), rows.indices.contains(index + offset) else { return }
        rows.swapAt(index, index + offset)
    }
    private func evidence(for id: UUID) -> String {
        original.first { $0.id == id }?.evidence.last?.source ?? "실제 전환 미확인"
    }
}

private struct InputDetailsEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft: InputRowDraft
    let adding: Bool
    let evidence: String
    let apply: (InputRowDraft) -> Void

    init(initial: InputRowDraft, adding: Bool, evidence: String, apply: @escaping (InputRowDraft) -> Void) {
        _draft = State(initialValue: initial)
        self.adding = adding; self.evidence = evidence; self.apply = apply
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            (adding ? Text("입력 추가") : Text("입력 편집")).font(.title2.bold())
            Form {
                TextField("값 (10진수)", text: $draft.code)
                Toggle("LG ALT 전송", isOn: $draft.alt)
                TextField("설명", text: $draft.name)
                Picker("메뉴 표시", selection: $draft.placement) {
                    ForEach(InputMenuPlacement.allCases, id: \.self) { Text(LocalizedStringKey($0.label)).tag($0) }
                }
                Picker("포트 종류", selection: $draft.kind) {
                    ForEach(InputPortKind.allCases, id: \.self) { kind in
                        Text(LocalizedStringKey(portName(kind))).tag(kind)
                    }
                }
                TextField("물리 포트 라벨", text: $draft.label)
            }
            Text(LocalizedStringKey(evidence)).font(.caption).foregroundStyle(.secondary)
            HStack {
                Button("닫기", role: .cancel) { dismiss() }
                Spacer()
                Button("목록에 반영") { apply(draft); dismiss() }.disabled(!draft.isValid)
            }
        }.padding(24).frame(width: 470)
    }

    private func portName(_ kind: InputPortKind) -> String {
        switch kind { case .usbC: "USB-C"; case .hdmi: "HDMI"; case .displayPort: "DisplayPort"; case .other: "기타"; case .unknown: "미지정" }
    }
}
