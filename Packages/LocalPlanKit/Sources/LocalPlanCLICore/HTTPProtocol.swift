import Foundation

public struct HTTPRequest: Sendable, Equatable {
    public let method: String
    public let target: String
    public let path: String
    public let queryItems: [String: String]
    public let headers: [String: String]
    public let body: Data

    public init(
        method: String,
        target: String,
        headers: [String: String],
        body: Data = Data()
    ) {
        self.method = method.uppercased()
        self.target = target

        var normalizedHeaders: [String: String] = [:]
        for (k, v) in headers {
            normalizedHeaders[k.lowercased()] = v
        }
        self.headers = normalizedHeaders
        self.body = body

        let components = URLComponents(string: "http://127.0.0.1\(target.hasPrefix("/") ? target : "/\(target)")")
        self.path = components?.path ?? target
        var items: [String: String] = [:]
        for item in components?.queryItems ?? [] {
            items[item.name] = item.value ?? ""
        }
        self.queryItems = items
    }

    public func header(_ name: String) -> String? {
        headers[name.lowercased()]
    }
}

public struct HTTPResponse: Sendable, Equatable {
    public let statusCode: Int
    public let reasonPhrase: String
    public let body: Data
    public let headers: [String: String]

    public init(statusCode: Int, reasonPhrase: String? = nil, body: Data, headers: [String: String] = [:]) {
        self.statusCode = statusCode
        self.reasonPhrase = reasonPhrase ?? Self.defaultReason(for: statusCode)
        self.body = body
        self.headers = headers
    }

    public static func json<T: Encodable>(_ value: T, statusCode: Int = 200) -> HTTPResponse {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = (try? encoder.encode(value)) ?? Data(#"{"error":{"code":"encoding_error","message":"JSON encode failed"}}"#.utf8)
        return HTTPResponse(statusCode: statusCode, body: data)
    }

    public static func error(statusCode: Int, code: String, message: String) -> HTTPResponse {
        struct Payload: Encodable {
            struct Detail: Encodable {
                let code: String
                let message: String
            }
            let error: Detail
        }
        return json(Payload(error: .init(code: code, message: message)), statusCode: statusCode)
    }

    public func serialize() -> Data {
        var lines: [String] = [
            "HTTP/1.1 \(statusCode) \(reasonPhrase)",
            "Content-Type: application/json; charset=utf-8",
            "Content-Length: \(body.count)",
            "Connection: close",
            "X-Content-Type-Options: nosniff"
        ]
        // CORS ヘッダ（Access-Control-*）は意図的に出力しない
        for (key, value) in headers.sorted(by: { $0.key < $1.key }) {
            let lower = key.lowercased()
            if lower.hasPrefix("access-control-") { continue }
            lines.append("\(key): \(value)")
        }

        let head = lines.joined(separator: "\r\n") + "\r\n\r\n"
        var data = Data(head.utf8)
        data.append(body)
        return data
    }

    private static func defaultReason(for code: Int) -> String {
        switch code {
        case 200: return "OK"
        case 201: return "Created"
        case 204: return "No Content"
        case 400: return "Bad Request"
        case 401: return "Unauthorized"
        case 403: return "Forbidden"
        case 404: return "Not Found"
        case 405: return "Method Not Allowed"
        case 409: return "Conflict"
        case 413: return "Payload Too Large"
        case 415: return "Unsupported Media Type"
        case 500: return "Internal Server Error"
        default: return "Response"
        }
    }
}

public enum HTTPParseState: Sendable, Equatable {
    case incomplete
    case complete(HTTPRequest)
    case payloadTooLarge
    case badRequest(String)
}

public enum HTTPParser {
    public static let maxHeaderBytes = 16 * 1024
    public static let maxBodyBytes = 1_048_576 // 1 MB

    public static func parse(_ buffer: Data) -> HTTPParseState {
        let delimiter = Data([0x0D, 0x0A, 0x0D, 0x0A]) // \r\n\r\n
        guard let headerRange = buffer.range(of: delimiter) else {
            if buffer.count > maxHeaderBytes {
                return .badRequest("Header too large")
            }
            return .incomplete
        }

        let headerData = buffer[..<headerRange.lowerBound]
        if headerData.count > maxHeaderBytes {
            return .badRequest("Header too large")
        }

        guard let headerString = String(data: headerData, encoding: .utf8) else {
            return .badRequest("Invalid header encoding")
        }

        let lines = headerString.components(separatedBy: "\r\n")
        guard let requestLine = lines.first, !requestLine.isEmpty else {
            return .badRequest("Empty request line")
        }

        let parts = requestLine.split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count == 3 else {
            return .badRequest("Malformed request line")
        }

        let method = String(parts[0])
        let target = String(parts[1])
        let version = String(parts[2])
        guard version == "HTTP/1.1" || version == "HTTP/1.0" else {
            return .badRequest("Unsupported HTTP version")
        }

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else {
                return .badRequest("Malformed header line")
            }
            let key = String(line[..<colon]).trimmingCharacters(in: .whitespaces).lowercased()
            let value = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            headers[key] = value
        }

        if headers["transfer-encoding"]?.lowercased().contains("chunked") == true {
            return .badRequest("Chunked transfer encoding is not supported")
        }

        let contentLength: Int
        if let rawLength = headers["content-length"] {
            guard let parsed = Int(rawLength), parsed >= 0 else {
                return .badRequest("Invalid Content-Length")
            }
            contentLength = parsed
        } else {
            contentLength = 0
        }

        if contentLength > maxBodyBytes {
            return .payloadTooLarge
        }

        let bodyStart = headerRange.upperBound
        let availableBody = buffer.count - bodyStart
        if availableBody < contentLength {
            return .incomplete
        }

        let body = Data(buffer[bodyStart..<(bodyStart + contentLength)])
        return .complete(HTTPRequest(method: method, target: target, headers: headers, body: body))
    }
}
