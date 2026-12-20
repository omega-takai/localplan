import AppState
import CoreDomain
import SwiftUI

struct CreateProjectSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var key = ""
    @State private var name = ""
    @State private var description = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("新規プロジェクト")
                .font(.title3.weight(.semibold))

            Form {
                TextField("Project Key（例: LP）", text: $key)
                TextField("プロジェクト名", text: $name)
                TextField("説明（任意）", text: $description, axis: .vertical)
                    .lineLimit(3...5)
            }
            .formStyle(.grouped)

            HStack {
                Spacer()
                Button("キャンセル") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button("作成") {
                    store.send(.createProject(CreateProjectInput(
                        key: key,
                        name: name,
                        description: description
                    )))
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                          name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 420)
    }
}
