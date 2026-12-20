import AppState
import CoreDomain
import SwiftUI

struct NotesCanvasView: View {
    @Environment(AppStore.self) private var store

    @State private var draggingNodeID: String?
    @State private var dragOffset: CGSize = .zero
    @State private var textDrafts: [String: String] = [:]
    @State private var newBoardTitle = ""
    @State private var isAddingBoard = false

    private let noteColors = ["yellow", "blue", "green", "pink", "purple"]

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()

            if let board = store.selectedNoteBoard {
                ScrollView([.horizontal, .vertical]) {
                    ZStack(alignment: .topLeading) {
                        dotGridCanvas
                            .frame(minWidth: 1200, minHeight: 800)

                        ForEach(board.nodes) { node in
                            stickyCard(node: node, in: board)
                        }
                    }
                    .frame(minWidth: 1200, minHeight: 800, alignment: .topLeading)
                }
                .background(Color(nsColor: .windowBackgroundColor))
                .onAppear { syncDrafts(from: board) }
                .onChange(of: board.id) { _, _ in syncDrafts(from: board) }
                .onChange(of: board.updatedAt) { _, _ in syncDrafts(from: board) }
            } else {
                ContentUnavailableView {
                    SwiftUI.Label("NoteBoard なし", systemImage: "note.text")
                } description: {
                    Text("「新規ボード」を作成して付箋メモを自由に配置できます。")
                } actions: {
                    Button("新規ボードを作成") {
                        store.send(.createNoteBoard(title: "アイデアボード"))
                    }
                    .buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .sheet(isPresented: $isAddingBoard) {
            VStack(alignment: .leading, spacing: 14) {
                Text("新規 NoteBoard を作成")
                    .font(.title3.weight(.semibold))
                TextField("ボード名", text: $newBoardTitle)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(createBoard)
                HStack {
                    Spacer()
                    Button("キャンセル") { isAddingBoard = false }
                    Button("作成") { createBoard() }
                        .buttonStyle(.borderedProminent)
                        .disabled(newBoardTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(20)
            .frame(width: 360)
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: 10) {
            if !store.noteBoards.isEmpty {
                Picker("ボード", selection: Binding(
                    get: { store.selectedNoteBoard?.id },
                    set: { store.send(.selectNoteBoard($0)) }
                )) {
                    ForEach(store.noteBoards) { board in
                        Text(board.title).tag(Optional(board.id))
                    }
                }
                .frame(width: 200)
            }

            Button {
                newBoardTitle = ""
                isAddingBoard = true
            } label: {
                SwiftUI.Label("新規ボード", systemImage: "plus.rectangle.on.rectangle")
            }
            .controlSize(.small)

            if let board = store.selectedNoteBoard {
                Button {
                    addStickyNode(to: board)
                } label: {
                    SwiftUI.Label("付箋追加", systemImage: "note.text.badge.plus")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                Spacer()

                Text("\(board.nodes.count) 枚")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)

                Button(role: .destructive) {
                    store.send(.deleteNoteBoard(board.id))
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
                .help("このボードを削除")
            } else {
                Spacer()
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.bar)
    }

    // MARK: - Canvas dot grid

    private var dotGridCanvas: some View {
        Canvas { context, size in
            let spacing: CGFloat = 24
            let dotSize: CGFloat = 2
            var y: CGFloat = spacing
            while y < size.height {
                var x: CGFloat = spacing
                while x < size.width {
                    let rect = CGRect(x: x, y: y, width: dotSize, height: dotSize)
                    context.fill(Path(ellipseIn: rect), with: .color(.secondary.opacity(0.22)))
                    x += spacing
                }
                y += spacing
            }
        }
    }

    // MARK: - Sticky card

    private func stickyCard(node: NoteStickyNode, in board: NoteBoard) -> some View {
        let baseColor = ColorTokens.color(for: node.colorToken)
        let isDragging = draggingNodeID == node.id
        let offsetX = node.x + (isDragging ? dragOffset.width : 0)
        let offsetY = node.y + (isDragging ? dragOffset.height : 0)
        let draft = textDrafts[node.id] ?? node.text

        return VStack(spacing: 0) {
            // Drag handle bar
            HStack(spacing: 6) {
                Image(systemName: "line.3.horizontal")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                Menu {
                    ForEach(noteColors, id: \.self) { token in
                        Button {
                            updateNodeColor(nodeID: node.id, colorToken: token, in: board)
                        } label: {
                            SwiftUI.Label(token, systemImage: node.colorToken == token ? "checkmark" : "circle.fill")
                        }
                    }
                } label: {
                    Circle()
                        .fill(baseColor)
                        .frame(width: 10, height: 10)
                        .overlay(Circle().stroke(.primary.opacity(0.25), lineWidth: 0.5))
                }
                .menuStyle(.borderlessButton)
                .frame(width: 16)

                if draft != node.text {
                    Button("保存") {
                        commitNodeText(nodeID: node.id, text: draft, in: board)
                    }
                    .controlSize(.mini)
                }

                Button {
                    deleteNode(nodeID: node.id, in: board)
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(baseColor.opacity(0.28))
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 2)
                    .onChanged { value in
                        draggingNodeID = node.id
                        dragOffset = value.translation
                    }
                    .onEnded { value in
                        let newX = max(8, node.x + value.translation.width)
                        let newY = max(8, node.y + value.translation.height)
                        draggingNodeID = nil
                        dragOffset = .zero
                        updateNodePosition(nodeID: node.id, x: newX, y: newY, in: board)
                    }
            )

            TextEditor(text: Binding(
                get: { textDrafts[node.id] ?? node.text },
                set: { textDrafts[node.id] = $0 }
            ))
            .font(.callout)
            .scrollContentBackground(.hidden)
            .padding(6)
            .background(baseColor.opacity(0.16))
        }
        .frame(width: node.width, height: node.height)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(baseColor.opacity(0.55), lineWidth: 1)
        )
        .shadow(color: .black.opacity(isDragging ? 0.22 : 0.10), radius: isDragging ? 8 : 3, y: isDragging ? 4 : 2)
        .offset(x: offsetX, y: offsetY)
    }

    // MARK: - Actions

    private func createBoard() {
        let trimmed = newBoardTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        store.send(.createNoteBoard(title: trimmed))
        isAddingBoard = false
    }

    private func syncDrafts(from board: NoteBoard) {
        var next: [String: String] = [:]
        for node in board.nodes {
            next[node.id] = node.text
        }
        textDrafts = next
    }

    private func addStickyNode(to board: NoteBoard) {
        let offset = Double(board.nodes.count % 8) * 28
        let newNode = NoteStickyNode(
            text: "",
            x: 60 + offset,
            y: 60 + offset,
            colorToken: noteColors[board.nodes.count % noteColors.count]
        )
        var updated = board.nodes
        updated.append(newNode)
        textDrafts[newNode.id] = ""
        store.send(.updateNoteBoard(id: board.id, title: nil, nodes: updated))
    }

    private func updateNodePosition(nodeID: String, x: Double, y: Double, in board: NoteBoard) {
        var updated = board.nodes
        guard let idx = updated.firstIndex(where: { $0.id == nodeID }) else { return }
        updated[idx].x = x
        updated[idx].y = y
        store.send(.updateNoteBoard(id: board.id, title: nil, nodes: updated))
    }

    private func updateNodeColor(nodeID: String, colorToken: String, in board: NoteBoard) {
        var updated = board.nodes
        guard let idx = updated.firstIndex(where: { $0.id == nodeID }) else { return }
        updated[idx].colorToken = colorToken
        store.send(.updateNoteBoard(id: board.id, title: nil, nodes: updated))
    }

    private func commitNodeText(nodeID: String, text: String, in board: NoteBoard) {
        var updated = board.nodes
        guard let idx = updated.firstIndex(where: { $0.id == nodeID }) else { return }
        updated[idx].text = text
        store.send(.updateNoteBoard(id: board.id, title: nil, nodes: updated))
    }

    private func deleteNode(nodeID: String, in board: NoteBoard) {
        var updated = board.nodes
        updated.removeAll { $0.id == nodeID }
        textDrafts.removeValue(forKey: nodeID)
        store.send(.updateNoteBoard(id: board.id, title: nil, nodes: updated))
    }
}
