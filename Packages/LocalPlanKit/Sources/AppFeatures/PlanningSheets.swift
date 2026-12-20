import AppKit
import AppState
import CoreDomain
import SwiftUI

public enum DirectoryPickerHelper {
    @MainActor
    public static func chooseDirectory(
        title: String,
        message: String,
        canCreateDirectories: Bool = true
    ) -> URL? {
        let panel = NSOpenPanel()
        panel.title = title
        panel.message = message
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = canCreateDirectories
        panel.allowsMultipleSelection = false
        return panel.runModal() == .OK ? panel.url : nil
    }
}

struct CreateCycleSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var description = ""
    @State private var startDate = Calendar(identifier: .gregorian).startOfDay(for: Date())
    @State private var endDate = Calendar(identifier: .gregorian).date(byAdding: .day, value: 13, to: Calendar(identifier: .gregorian).startOfDay(for: Date())) ?? Date()
    @State private var status: CycleStatus = .planned

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("新規 Cycle を作成")
                .font(.title3.weight(.semibold))

            Form {
                TextField("名前", text: $name)
                TextField("説明（任意）", text: $description)
                DatePicker("開始日", selection: $startDate, displayedComponents: .date)
                DatePicker("終了日", selection: $endDate, displayedComponents: .date)
                Picker("状態", selection: $status) {
                    ForEach(CycleStatus.allCases, id: \.self) { value in
                        Text(value.rawValue).tag(value)
                    }
                }
            }
            .formStyle(.grouped)

            HStack {
                Spacer()
                Button("キャンセル") { dismiss() }
                Button("作成") {
                    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { return }
                    store.send(.createCycle(
                        name: trimmed,
                        description: description.trimmingCharacters(in: .whitespacesAndNewlines),
                        startDate: startDate,
                        endDate: max(startDate, endDate),
                        status: status
                    ))
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 420)
    }
}

struct RolloverCycleSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var fromCycleID: String = ""
    @State private var toCycleID: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Cycle 繰越（未完了 Issue 移動）")
                .font(.title3.weight(.semibold))

            Text("移動元 Cycle にある未完了・未アーカイブの Issue を移動先 Cycle へ移します。")
                .font(.callout)
                .foregroundStyle(.secondary)

            Form {
                Picker("移動元", selection: $fromCycleID) {
                    ForEach(store.cycles) { cycle in
                        Text(cycle.name).tag(cycle.id)
                    }
                }
                Picker("移動先", selection: $toCycleID) {
                    ForEach(store.cycles) { cycle in
                        Text(cycle.name).tag(cycle.id)
                    }
                }
            }
            .formStyle(.grouped)

            HStack {
                Spacer()
                Button("キャンセル") { dismiss() }
                Button("繰越を実行") {
                    guard !fromCycleID.isEmpty, !toCycleID.isEmpty, fromCycleID != toCycleID else { return }
                    store.send(.rolloverCycle(fromCycleID: fromCycleID, toCycleID: toCycleID))
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(fromCycleID.isEmpty || toCycleID.isEmpty || fromCycleID == toCycleID)
            }
        }
        .padding(20)
        .frame(width: 420)
        .onAppear {
            fromCycleID = store.cycleFilter ?? store.cycles.first?.id ?? ""
            toCycleID = store.cycles.first(where: { $0.id != fromCycleID })?.id ?? ""
        }
    }
}

struct CreateInitiativeSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var description = ""
    @State private var status: InitiativeStatus = .planned
    @State private var hasTargetDate = false
    @State private var targetDate = Date()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("新規 Initiative を作成")
                .font(.title3.weight(.semibold))

            Form {
                TextField("名前", text: $name)
                TextField("説明（任意）", text: $description)
                Picker("状態", selection: $status) {
                    ForEach(InitiativeStatus.allCases, id: \.self) { value in
                        Text(value.rawValue).tag(value)
                    }
                }
                Toggle("目標日を設定", isOn: $hasTargetDate)
                if hasTargetDate {
                    DatePicker("目標日", selection: $targetDate, displayedComponents: .date)
                }
            }
            .formStyle(.grouped)

            HStack {
                Spacer()
                Button("キャンセル") { dismiss() }
                Button("作成") {
                    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { return }
                    store.send(.createInitiative(
                        name: trimmed,
                        description: description.trimmingCharacters(in: .whitespacesAndNewlines),
                        status: status,
                        targetDate: hasTargetDate ? targetDate : nil
                    ))
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 420)
    }
}

struct ManageCustomFieldsSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var newName = ""
    @State private var newType: CustomFieldType = .text
    @State private var optionsCSV = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("カスタムフィールド管理")
                .font(.title3.weight(.semibold))

            if store.customFields.isEmpty {
                Text("カスタムフィールドはまだ定義されていません。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            } else {
                List {
                    ForEach(store.customFields) { field in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(field.name)
                                    .font(.callout.weight(.medium))
                                Text(fieldSubtitle(field))
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button(role: .destructive) {
                                store.send(.deleteCustomField(field.id))
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }
                .frame(minHeight: 120, maxHeight: 200)
            }

            Divider()

            Text("新規フィールド追加")
                .font(.headline)

            Form {
                TextField("フィールド名", text: $newName)
                Picker("型", selection: $newType) {
                    ForEach(CustomFieldType.allCases, id: \.self) { type in
                        Text(type.rawValue).tag(type)
                    }
                }
                if newType == .select {
                    TextField("選択肢（カンマ区切り）", text: $optionsCSV)
                }
            }
            .formStyle(.grouped)

            HStack {
                Button("追加") {
                    let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { return }
                    let options = newType == .select
                        ? optionsCSV
                            .split(separator: ",")
                            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                            .filter { !$0.isEmpty }
                        : []
                    store.send(.createCustomField(name: trimmed, fieldType: newType, options: options))
                    newName = ""
                    optionsCSV = ""
                }
                .buttonStyle(.borderedProminent)
                .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                Spacer()

                Button("閉じる") { dismiss() }
            }
        }
        .padding(20)
        .frame(width: 460)
    }

    private func fieldSubtitle(_ field: CustomField) -> String {
        if field.fieldType == .select && !field.options.isEmpty {
            return "\(field.fieldType.rawValue) [\(field.options.joined(separator: ", "))]"
        }
        return field.fieldType.rawValue
    }
}

struct SaveViewSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("現在のビューを保存")
                .font(.title3.weight(.semibold))

            Text("表示モード（\(store.viewMode.title)）と現在のフィルタ条件を保存します。")
                .font(.callout)
                .foregroundStyle(.secondary)

            TextField("ビュー名（例: 進行中の緊急タスク）", text: $name)
                .textFieldStyle(.roundedBorder)
                .onSubmit(save)

            HStack {
                Spacer()
                Button("キャンセル") { dismiss() }
                Button("保存") { save() }
                    .buttonStyle(.borderedProminent)
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 400)
    }

    private func save() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        store.send(.saveCurrentView(name: trimmed))
        dismiss()
    }
}
