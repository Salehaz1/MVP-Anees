import Foundation

/// HTTP plumbing for `AneesAPI`.
///
/// Kept apart from the endpoint list so the surface above reads as a catalogue
/// of what the backend offers, rather than being buried in request building.
extension AneesAPI {

    // MARK: - Verbs

    func get<Response: Decodable>(
        _ path: String,
        query: [URLQueryItem] = [],
        authenticated: Bool = true
    ) async throws -> Response {
        try await send(
            method: "GET", path: path, query: query,
            body: nil, authenticated: authenticated
        )
    }

    func post<Response: Decodable>(
        _ path: String,
        query: [URLQueryItem] = [],
        body: some Encodable,
        idempotencyKey: String? = nil
    ) async throws -> Response {
        try await send(
            method: "POST", path: path, query: query,
            body: try JSONEncoder.api.encode(body), authenticated: true,
            idempotencyKey: idempotencyKey
        )
    }

    // MARK: - Core

    private func send<Response: Decodable>(
        method: String,
        path: String,
        query: [URLQueryItem],
        body: Data?,
        authenticated: Bool,
        idempotencyKey: String? = nil
    ) async throws -> Response {
        var request = try await makeRequest(
            method: method, path: path, query: query, authenticated: authenticated,
            idempotencyKey: idempotencyKey
        )
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return try decode(try await perform(request))
    }

    /// Multipart upload, for the audio and image endpoints.
    ///
    /// Built by hand rather than pulled from a dependency: it is one boundary
    /// and a handful of parts, and the alternative is a package the app would
    /// otherwise have no use for.
    func upload<Response: Decodable>(
        _ path: String,
        fields: [String: String],
        fileField: String,
        filename: String,
        mimeType: String,
        data: Data,
        idempotencyKey: String? = nil
    ) async throws -> Response {
        var request = try await makeRequest(
            method: "POST", path: path, query: [], authenticated: true,
            idempotencyKey: idempotencyKey
        )

        let boundary = "anees.\(UUID().uuidString)"
        request.setValue(
            "multipart/form-data; boundary=\(boundary)",
            forHTTPHeaderField: "Content-Type"
        )

        var payload = Data()
        func append(_ string: String) {
            payload.append(Data(string.utf8))
        }

        for (name, value) in fields {
            append("--\(boundary)\r\n")
            append("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n")
            append("\(value)\r\n")
        }

        append("--\(boundary)\r\n")
        append(
            "Content-Disposition: form-data; name=\"\(fileField)\"; "
            + "filename=\"\(filename)\"\r\n"
        )
        append("Content-Type: \(mimeType)\r\n\r\n")
        payload.append(data)
        append("\r\n--\(boundary)--\r\n")

        request.httpBody = payload
        return try decode(try await perform(request))
    }

    // MARK: - Plumbing

    private func makeRequest(
        method: String, path: String, query: [URLQueryItem], authenticated: Bool,
        idempotencyKey: String? = nil
    ) async throws -> URLRequest {
        let url = baseURL
            .appendingPathComponent("api/v1")
            .appendingPathComponent(path)

        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            throw APIError.badURL
        }
        if !query.isEmpty { components.queryItems = query }
        guard let final = components.url else { throw APIError.badURL }

        var request = URLRequest(url: final)
        request.httpMethod = method
        // Generous: story generation makes two model calls, and the backend's
        // own AI timeout is 30s per call. A client timeout shorter than the
        // server's would abandon work that was about to succeed.
        request.timeoutInterval = 90

        if authenticated {
            guard let token = await tokenProvider() else {
                throw APIError.unauthenticated
            }
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        // Metered endpoints (stories, reading, writing, pronunciation,
        // handwriting, the word game) require one; the backend ignores it
        // elsewhere. The caller passes the key of the user's action
        // (`ActionKey`), so a retry after a lost response carries the same key
        // and gets the first result back instead of a second charge. A request
        // with no action key gets a fresh one.
        if method == "POST" {
            request.setValue(idempotencyKey ?? UUID().uuidString, forHTTPHeaderField: "Idempotency-Key")
        }

        return request
    }

    private func perform(_ request: URLRequest) async throws -> Data {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError where error.code == .timedOut {
            throw APIError.timedOut
        } catch {
            throw APIError.offline
        }

        guard let http = response as? HTTPURLResponse else {
            throw APIError.server(status: 0, code: nil, message: nil)
        }
        guard (200..<300).contains(http.statusCode) else {
            if http.statusCode == 401 {
                // One place, so no screen can forget it.
                await onUnauthorized()
            }
            // The backend returns {code, message} with an Arabic message written
            // for a parent. Surfacing that beats inventing a client-side string,
            // because the server knows what actually went wrong.
            let payload = try? JSONDecoder.api.decode(APIErrorBody.self, from: data)
            throw APIError.server(
                status: http.statusCode, code: payload?.code, message: payload?.message
            )
        }
        return data
    }

    private func decode<Response: Decodable>(_ data: Data) throws -> Response {
        do {
            return try JSONDecoder.api.decode(Response.self, from: data)
        } catch {
            throw APIError.decoding(String(describing: error))
        }
    }
}

// MARK: - Errors

enum APIError: LocalizedError, Equatable {
    case badURL
    case unauthenticated
    case offline
    case timedOut
    case decoding(String)
    case server(status: Int, code: String?, message: String?)

    var errorDescription: String? {
        switch self {
        case .unauthenticated:
            return "انتهت الجلسة. الرجاء تسجيل الدخول مرة أخرى"
        case .offline:
            #if DEBUG
            // In development the usual cause is a stopped backend rather than a
            // missing network, and "check your internet" sends you looking in
            // the wrong place. Release builds keep the plain message — a parent
            // cannot start a server.
            // Isolated because bidi reordering split the path across the line
            // break as "." then "scripts/dev.sh", which is not a command
            // anyone can run.
            return "تعذّر الاتصال بالخادم. تأكد من تشغيله: \("./scripts/dev.sh".forcedLTR)"
            #else
            return "تعذّر الاتصال. تحقق من الإنترنت وحاول مرة أخرى"
            #endif
        case .timedOut:
            return "استغرق الأمر وقتًا طويلًا. حاول مرة أخرى"
        case .server(_, _, let message?):
            // The server's own Arabic message, which is more specific than
            // anything the client could guess.
            return message
        case .server(let status, _, nil) where status >= 500:
            return "الخدمة غير متاحة مؤقتًا. حاول بعد قليل"
        case .badURL, .decoding, .server:
            return "حدث خطأ غير متوقع. حاول مرة أخرى"
        }
    }

    /// True when retrying the same request could plausibly succeed.
    var isRetryable: Bool {
        switch self {
        case .offline, .timedOut:
            return true
        case .server(let status, _, _):
            return status >= 500 || status == 429
        default:
            return false
        }
    }

    /// True when the session is gone and the user must sign in again.
    var requiresReauthentication: Bool {
        switch self {
        case .unauthenticated:
            return true
        case .server(let status, _, _):
            return status == 401
        default:
            return false
        }
    }
}

struct APIErrorBody: Decodable {
    let code: String?
    let message: String?
}

struct EmptyBody: Encodable {}

extension JSONEncoder {
    static let api: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        return encoder
    }()
}

extension JSONDecoder {
    static let api: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            if let date = ISO8601DateFormatter.withFractionalSeconds.date(from: text) {
                return date
            }
            if let date = ISO8601DateFormatter.plain.date(from: text) { return date }
            throw DecodingError.dataCorrupted(
                .init(codingPath: decoder.codingPath, debugDescription: "bad date: \(text)")
            )
        }
        return decoder
    }()
}
