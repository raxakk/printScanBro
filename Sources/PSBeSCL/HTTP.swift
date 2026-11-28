// SPDX-License-Identifier: MIT
import Foundation

public struct Request {
    public let method, path: String
    public let headers: [String: String] // names in lower case
    public let body: Data

    /// Returns nil while the request is incomplete, throws if it is unusable.
    public static func parse(_ data: Data) throws -> Request? {
        struct Bad: Error {}
        guard let end = data.range(of: Data("\r\n\r\n".utf8)) else {
            if data.count > 16_384 { throw Bad() }
            return nil
        }
        var lines = String(decoding: data[data.startIndex..<end.lowerBound], as: UTF8.self)
            .components(separatedBy: "\r\n")
        let first = lines.removeFirst().split(separator: " ")
        guard first.count == 3 else { throw Bad() }
        var headers: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { throw Bad() }
            headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        guard headers["transfer-encoding"] == nil else { throw Bad() }
        let length = headers["content-length"].map { Int($0) ?? -1 } ?? 0
        guard (0...65_536).contains(length) else { throw Bad() }
        let body = data[end.upperBound...]
        if body.count < length { return nil }
        return Request(method: String(first[0]), path: String(first[1]), headers: headers, body: Data(body.prefix(length)))
    }

    /// Web pages can reach local servers. Only accept requests that name this
    /// machine as host and do not come from a page.
    public var isLocalClient: Bool {
        guard headers["origin"] == nil, let host = headers["host"] else { return false }
        // Strip the port; IPv6 addresses come in brackets.
        var name = host.lowercased()
        if let colon = name.lastIndex(of: ":"), !name[colon...].contains("]") { name = String(name[..<colon]) }
        return ["localhost", "localhost.", "127.0.0.1", "[::1]"].contains(name)
    }
}

public struct Response {
    public var status: Int
    public var headers: [String: String]
    public var body: Data

    public init(_ status: Int, headers: [String: String] = [:], body: Data = Data()) {
        (self.status, self.headers, self.body) = (status, headers, body)
    }

    public static func xml(_ text: String) -> Response {
        Response(200, headers: ["Content-Type": "text/xml"], body: Data(text.utf8))
    }

    public var data: Data {
        let reasons = [200: "OK", 201: "Created", 400: "Bad Request", 403: "Forbidden", 404: "Not Found",
                       409: "Conflict", 500: "Internal Server Error", 503: "Service Unavailable"]
        var head = "HTTP/1.1 \(status) \(reasons[status] ?? "Error")\r\n"
        for (name, value) in headers { head += "\(name): \(value)\r\n" }
        head += "Content-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        return Data(head.utf8) + body
    }
}
