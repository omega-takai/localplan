import AppState
import CoreDomain
import SwiftUI

struct QuickInputPaletteView: View {
    @Environment(AppStore.self) private var store

    @State private var title = ""
    @State private var priority: IssuePriority = .none
    @State private var selectedColumnID: String?
    @FocusState private var isTitleFocused: Bool

    var body: some View {
        ZStack {
            Color.black.opacity(0.22)
                .ignoresSafeArea()
                .onTapGesture {
                    store.send(.setQuickInputPresented(false))
                }

            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Image(systemName: "plus.circle.fill")
                        .foregroundStyle(Color.accentColor)
                    Text("クイック Issue 登録")
                        .font(.headline)
                    Spacer()
                    Text("Esc で閉じる")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                TextField("Issue タイトルを入力して Enter…", text: $title)
                    .textFieldStyle(.roundedBorder)
                    .font(.body)
                    .focused($isTitleFocused)
                    .onSubmit(submit)

                HStack(spacing: 12) {
                    Picker("列", selection: Binding(
                        get: { selectedColumnID ?? store.columns.first?.id ?? "" },
                        set: { selectedColumnID = $0 }
                    )) {
                        ForEach(store.columns) { col in
                            Text(col.name).tag(col.id)
                        }
                    }
                    .frame(width: 170)

                    Picker("優先度", selection: $priority) {
                        ForEach(IssuePriority.allCases, id: \.self) { p in
                            Text(p.label).tag(p)
                        }
                    }
                    .frame(width: 140)

                    Spacer()

                    Button("キャンセル") {
                        store.send(.setQuickInputPresented(false))
                    }
                    .keyboardShortcut(.cancelAction)

                    Button("作成") {
                        submit()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || store.selectedProjectID == nil)
                }
            }
            .padding(18)
            .frame(width: 540)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .stroke(.primary.opacity(0.12), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.25), radius: 24, y: 12)
        }
        .onAppear {
            selectedColumnID = store.columns.first(where: { $0.category == .todo })?.id ?? store.columns.first?.id
            isTitleFocused = true
        }
        .onExitCommand {
            store.send(.setQuickInputPresented(false))
        }
    }

    private func submit() {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let projectID = store.selectedProjectID else { return }
        store.send(.createIssue(CreateIssueInput(
            projectKeyOrID: projectID,
            title: trimmed,
            columnIdentifier: selectedColumnID,
            priority: priority
        )))
        title = ""
        priority = .none
    }
}
