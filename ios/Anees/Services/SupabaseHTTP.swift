import Foundation

/// Thin HTTP layer over Supabase's REST surfaces (GoTrue for auth, PostgREST for
/// data).
///
/// Hand-rolled rather than using the Supabase Swift SDK, deliberately:
///
/// - Anees needs four auth endpoints and simple CRUD, not realtime, storage
///   buckets, or edge functions. The SDK is a large dependency for that.
/// - The project is developed in VS Code without Xcode, where SPM dependencies
///   cannot be resolved or compiled. Every line here is verified by
///   `scripts/typecheck-ios.sh`; an SDK's would not be.
/// - The build spec routes AI and business logic through FastAPI anyway, so the
///   iOS surface area against Supabase stays small by design.
///
/// The cost is manual token refresh, implemented in `SupabaseAuthService`.
struct SupabaseHTTP: Sendable {
    let baseURL: URL
    let anonKey: String
    private let session: URLSession

    init(baseURL: URL, anonKey: String, session: URLSession = .shared) {
        self.baseURL = baseURL
        self.anonKey = anonKey
        self.session = session
    }

    enum Method: String {
        case get = "GET"
        case post = "POST"
        case patch = "PATCH"
        case delete = "DELETE"
    }

    /// Performs a request and decodes the response body.
    func request<Response: Decodable>(
        _ method: Method,
        path: String,
        query: [URLQueryItem] = [],
        body: (any Encodable)? = nil,
        accessToken: String? = nil,
        headers: [String: String] = [:]
    ) async throws -> Response {
        let data = try await requestData(
            method, path: path, query: query, body: body,
            accessToken: accessToken, headers: headers
        )
        do {
            return try JSONDecoder.supabase.decode(Response.self, from: data)
        } catch {
            throw SupabaseError.decoding(String(describing: error))
        }
    }

    /// Performs a request whose response body is ignored.
    @discardableResult
    func requestData(
        _ method: Method,
        path: String,
        query: [URLQueryItem] = [],
        body: (any Encodable)? = nil,
        accessToken: String? = nil,
        headers: [String: String] = [:]
    ) async throws -> Data {
        guard var components = URLComponents(
            url: baseURL.appendingPathComponent(path),
            resolvingAgainstBaseURL: false
        ) else {
            throw SupabaseError.badURL
        }
        if !query.isEmpty { components.queryItems = query }
        guard let url = components.url else { throw SupabaseError.badURL }

        var request = URLRequest(url: url)
        request.httpMethod = method.rawValue
        request.timeoutInterval = 30

        // `apikey` identifies the project; `Authorization` identifies the user.
        // Before sign-in both carry the anon key, which is what makes the request
        // resolve to the `anon` role — a role deliberately granted nothing.
        request.setValue(anonKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(accessToken ?? anonKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        for (field, value) in headers {
            request.setValue(value, forHTTPHeaderField: field)
        }

        if let body {
            request.httpBody = try JSONEncoder.supabase.encode(AnyEncodable(body))
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw SupabaseError.transport(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else {
            throw SupabaseError.transport("non-HTTP response")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw SupabaseError.api(
                status: http.statusCode,
                detail: SupabaseErrorBody.decode(from: data)
            )
        }
        return data
    }
}

// MARK: - Errors

enum SupabaseError: Error {
    case badURL
    case transport(String)
    case decoding(String)
    case api(status: Int, detail: SupabaseErrorBody)
}

/// Supabase has emitted several error shapes across GoTrue and PostgREST
/// versions. Rather than pin to one, decode whichever fields are present.
struct SupabaseErrorBody: Sendable {
    let code: String?
    let message: String?

    static func decode(from data: Data) -> SupabaseErrorBody {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return SupabaseErrorBody(code: nil, message: nil)
        }
        let code = (object["error_code"] as? String)
            ?? (object["code"] as? String)
            ?? (object["error"] as? String)
        let message = (object["msg"] as? String)
            ?? (object["message"] as? String)
            ?? (object["error_description"] as? String)
        return SupabaseErrorBody(code: code, message: message)
    }
}

// MARK: - Coding

/// Lets a heterogeneous `Encodable` be passed as a request body without making
/// every call site generic.
private struct AnyEncodable: Encodable {
    private let encode: (Encoder) throws -> Void

    init(_ wrapped: any Encodable) {
        encode = { encoder in try wrapped.encode(to: encoder) }
    }

    func encode(to encoder: Encoder) throws {
        try encode(encoder)
    }
}

extension JSONEncoder {
    /// PostgREST columns are snake_case; Swift properties are camelCase.
    static let supabase: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()
}

extension JSONDecoder {
    static let supabase: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        // Postgres timestamptz carries fractional seconds, which the plain
        // .iso8601 strategy rejects. Accept both.
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            if let date = ISO8601DateFormatter.withFractionalSeconds.date(from: text) {
                return date
            }
            if let date = ISO8601DateFormatter.plain.date(from: text) {
                return date
            }
            throw DecodingError.dataCorrupted(
                .init(codingPath: decoder.codingPath, debugDescription: "unparseable date: \(text)")
            )
        }
        return decoder
    }()
}

extension ISO8601DateFormatter {
    static let withFractionalSeconds: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    static let plain: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()
}
