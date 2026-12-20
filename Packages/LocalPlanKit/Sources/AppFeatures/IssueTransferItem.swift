import CoreTransferable
import Foundation
import UniformTypeIdentifiers

public struct IssueTransferItem: Codable, Sendable, Equatable, Transferable {
    public let issueID: String

    public init(issueID: String) {
        self.issueID = issueID
    }

    public static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .utf8PlainText)
    }
}
