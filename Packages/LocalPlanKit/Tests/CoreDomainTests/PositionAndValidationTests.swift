import CoreDomain
import Foundation
import Testing

@Suite("PositionAndValidation")
struct PositionAndValidationTests {
    @Test("appendPosition increments by default step")
    func appendPositions() {
        #expect(PositionOrdering.appendPosition(after: nil) == 1024.0)
        #expect(PositionOrdering.appendPosition(after: 1024.0) == 2048.0)
    }

    @Test("insertPosition calculates midpoint and detects rebalance threshold")
    func insertPositions() {
        #expect(PositionOrdering.insertPosition(before: nil, after: nil) == 1024.0)
        #expect(PositionOrdering.insertPosition(before: 1024.0, after: 2048.0) == 1536.0)
        #expect(PositionOrdering.insertPosition(before: nil, after: 1024.0) == 0.0)
        #expect(PositionOrdering.insertPosition(before: 10.0, after: 10.0 + 1e-7) == nil)
        #expect(PositionOrdering.rebalancedPositions(count: 3) == [1024.0, 2048.0, 3072.0])
    }

    @Test("ProjectKeyValidator normalizes valid keys and rejects invalid ones")
    func projectKeyValidation() throws {
        #expect(try ProjectKeyValidator.normalize(" lp ") == "LP")
        #expect(try ProjectKeyValidator.normalize("abc123") == "ABC123")

        #expect(throws: DomainError.self) {
            _ = try ProjectKeyValidator.normalize("")
        }
        #expect(throws: DomainError.self) {
            _ = try ProjectKeyValidator.normalize("1ABC")
        }
        #expect(throws: DomainError.self) {
            _ = try ProjectKeyValidator.normalize("LP-1")
        }
        #expect(throws: DomainError.self) {
            _ = try ProjectKeyValidator.normalize("ABCDEFGHIJK")
        }
    }

    @Test("parseIssueKey parses KEY-NUMBER format")
    func parseIssueKey() {
        let parsed = ProjectKeyValidator.parseIssueKey("lp-42")
        #expect(parsed?.projectKey == "LP")
        #expect(parsed?.number == 42)
        #expect(ProjectKeyValidator.parseIssueKey("LP-0") == nil)
        #expect(ProjectKeyValidator.parseIssueKey("550e8400-e29b-41d4-a716-446655440000") == nil)
    }

    @Test("DateFormatting parses ISO-8601 and date-only strings")
    func dateFormatting() {
        #expect(DateFormatting.parse("2026-12-31") != nil)
        #expect(DateFormatting.parse("2026-12-31T10:20:30Z") != nil)
        #expect(DateFormatting.parse("2026-12-31T10:20:30.123Z") != nil)
        #expect(DateFormatting.parse("not-a-date") == nil)
    }
}
