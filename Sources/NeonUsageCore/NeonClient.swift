import Foundation

public struct NeonClient: Sendable {
    public let transport: any NeonTransport

    public init(transport: any NeonTransport) {
        self.transport = transport
    }

    static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .custom { decoder in
            let string = try decoder.singleValueContainer().decode(String.self)
            guard let date = NeonDate.parse(string) else {
                throw DecodingError.dataCorrupted(
                    .init(codingPath: decoder.codingPath, debugDescription: "bad date \(string)")
                )
            }
            return date
        }
        do {
            return try decoder.decode(type, from: data)
        } catch {
            throw NeonError.decoding(String(describing: error))
        }
    }

    public func currentUser() async throws -> NeonUser {
        try Self.decode(NeonUser.self, from: try await transport.get("/users/me"))
    }

    public func organizations() async throws -> [Organization] {
        let data = try await transport.get("/users/me/organizations")
        return try Self.decode(RawOrganizationsResponse.self, from: data).organizations ?? []
    }

    public func projects(orgId: String) async throws -> [Project] {
        let pageSize = 100
        var all: [Project] = []
        var cursor: String?
        while true {
            var query = [
                URLQueryItem(name: "org_id", value: orgId),
                URLQueryItem(name: "limit", value: String(pageSize)),
            ]
            if let cursor { query.append(URLQueryItem(name: "cursor", value: cursor)) }
            let page = try Self.decode(RawProjectsResponse.self, from: try await transport.get("/projects", query: query))
            let items = page.projects ?? []
            all += items
            // Neon returns a cursor even on the last page, so stop on a short page too.
            guard items.count == pageSize, let next = page.pagination?.cursor, next != cursor else { break }
            cursor = next
        }
        return all
    }

    func consumption(orgId: String, query usage: UsageQuery) async throws -> [RawProjectConsumption] {
        let pageSize = 100
        var all: [RawProjectConsumption] = []
        var cursor: String?
        while true {
            var query = [
                URLQueryItem(name: "org_id", value: orgId),
                URLQueryItem(name: "from", value: NeonDate.string(usage.from)),
                URLQueryItem(name: "to", value: NeonDate.string(usage.to)),
                URLQueryItem(name: "granularity", value: usage.granularity.rawValue),
                URLQueryItem(name: "metrics", value: usage.metrics.map(\.rawValue).joined(separator: ",")),
                URLQueryItem(name: "limit", value: String(pageSize)),
            ]
            if let cursor { query.append(URLQueryItem(name: "cursor", value: cursor)) }
            let data = try await transport.get("/consumption_history/v2/projects", query: query)
            let page = try Self.decode(RawConsumptionResponse.self, from: data)
            let items = page.projects ?? []
            all += items
            guard !items.isEmpty, let next = page.pagination?.cursor, next != cursor else { break }
            cursor = next
        }
        return all
    }
}
