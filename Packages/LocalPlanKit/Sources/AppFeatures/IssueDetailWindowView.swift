import AppState
import CoreDomain
import SwiftUI

public struct IssueDetailWindowView: View {
    @Environment(AppStore.self) private var store
    public let issueID: String

    public init(issueID: String) {
        self.issueID = issueID
    }

    public var body: some View {
        if let detail = store.loadIssueDetail(idOrKey: issueID) {
            IssueDetailEditorView(detail: detail, showOpenInWindowButton: false)
                .navigationTitle("\(detail.issue.key) — \(detail.issue.title)")
                .frame(minWidth: 480, minHeight: 560)
        } else {
            ContentUnavailableView(
                "Issue が見つかりません",
                systemImage: "questionmark.folder",
                description: Text("削除されたか、共有データディレクトリが未接続です。")
            )
            .frame(minWidth: 380, minHeight: 280)
        }
    }
}
