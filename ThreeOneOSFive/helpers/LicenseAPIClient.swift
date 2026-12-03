import Combine
import Foundation
import Security

struct LicenseAPIConfiguration {
    static var baseURL: URL? {
        if let value = Bundle.main.object(forInfoDictionaryKey: "LicenseAPIBaseURL") as? String,
           let url = URL(string: value), url.scheme == "https",
           url.host != nil, !value.localizedCaseInsensitiveContains("example.com") {
            return url
        }
        return nil
    }
}

struct LicenseActivationRequest: Encodable {
    let key: String
    let deviceID: String

    enum CodingKeys: String, CodingKey {
        case key
        case deviceID = "device_id"
    }
}

struct LicenseActivationResponse: Decodable {
    let valid: Bool
    let sessionToken: String?
    let expiresAt: Date?
    let message: String?

    enum CodingKeys: String, CodingKey {
        case valid
        case sessionToken = "session_token"
        case expiresAt = "expires_at"
        case message
    }
}

enum LicenseAPIError: LocalizedError {
    case invalidURL
    case invalidResponse
    case rejected(String)
    case network(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL: return "The license server URL is not configured."
        case .invalidResponse: return "The license server returned an invalid response."
        case .rejected(let message): return message
        case .network(let message): return message
        }
    }
}

struct LicenseAPIClient {
    let baseURL: URL?
    let session: URLSession

    init(baseURL: URL? = LicenseAPIConfiguration.baseURL, session: URLSession = .shared) {
        self.baseURL = baseURL
        self.session = session
    }

    func activate(key: String, deviceID: String) async throws -> LicenseActivationResponse {
        guard let baseURL else { throw LicenseAPIError.invalidURL }
        let endpoint = baseURL.appendingPathComponent("v1/licenses/activate")
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = try JSONEncoder().encode(
            LicenseActivationRequest(key: key, deviceID: deviceID)
        )

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw LicenseAPIError.invalidResponse
            }
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let result = try decoder.decode(LicenseActivationResponse.self, from: data)
            guard http.statusCode == 200, result.valid else {
                throw LicenseAPIError.rejected(result.message ?? "This key is invalid or expired.")
            }
            return result
        } catch let error as LicenseAPIError {
            throw error
        } catch {
            throw LicenseAPIError.network(error.localizedDescription)
        }
    }

    func validate(key: String, deviceID: String) async throws -> LicenseActivationResponse {
        guard let baseURL else { throw LicenseAPIError.invalidURL }
        let endpoint = baseURL.appendingPathComponent("v1/licenses/validate")
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(LicenseActivationRequest(key: key, deviceID: deviceID))
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                throw LicenseAPIError.invalidResponse
            }
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let result = try decoder.decode(LicenseActivationResponse.self, from: data)
            if !result.valid { throw LicenseAPIError.rejected(result.message ?? "License expired or revoked.") }
            return result
        } catch let error as LicenseAPIError {
            throw error
        } catch {
            throw LicenseAPIError.network(error.localizedDescription)
        }
    }
}

struct DeviceIdentity {
    private static let service = "com.blazedx.injector.license"
    private static let account = "device-id"

    static var current: String {
        if let existing = read(), !existing.isEmpty { return existing }
        let value = UUID().uuidString.lowercased()
        save(value)
        return value
    }

    private static func read() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func save(_ value: String) {
        let data = Data(value.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        SecItemDelete(query as CFDictionary)
        SecItemAdd(query as CFDictionary, nil)
    }
}

private enum LicenseSecretStore {
    private static let service = "com.blazedx.injector.license"

    static func read(account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func write(_ value: String, account: String) {
        let lookup: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let item: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: Data(value.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        SecItemDelete(lookup as CFDictionary)
        SecItemAdd(item as CFDictionary, nil)
    }

    static func delete(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}

@MainActor
final class LicenseSession: ObservableObject {
    @Published private(set) var isAuthorized = false
    @Published private(set) var isLoading = false
    @Published private(set) var isChecking = true
    @Published var errorMessage: String?
    @Published private(set) var licenseKeyName: String?
    @Published private(set) var licenseExpiresAt: Date?

    var licenseDaysRemaining: Int? {
        guard let licenseExpiresAt else { return nil }
        return max(0, Int(ceil(licenseExpiresAt.timeIntervalSinceNow / 86_400)))
    }

    private let client: LicenseAPIClient
    private let deviceID = DeviceIdentity.current
    private let sessionTokenAccount = "session-token"
    private let licenseKeyAccount = "license-key"
    private var sessionGeneration = 0

    init(client: LicenseAPIClient = LicenseAPIClient()) {
        self.client = client
    }

    func refresh() async {
        guard !isLoading else { return }
        guard let key = LicenseSecretStore.read(account: licenseKeyAccount), !key.isEmpty else {
            isAuthorized = false
            isChecking = false
            return
        }
        let requestGeneration = sessionGeneration
        isChecking = !isAuthorized
        defer { isChecking = false }
        do {
            let response = try await client.validate(key: key, deviceID: deviceID)
            guard requestGeneration == sessionGeneration,
                  LicenseSecretStore.read(account: licenseKeyAccount) == key else { return }
            licenseKeyName = key
            licenseExpiresAt = response.expiresAt
            isAuthorized = true
            errorMessage = nil
        } catch {
            guard requestGeneration == sessionGeneration else { return }
            isAuthorized = false
            errorMessage = error.localizedDescription
        }
    }

    func activate(key: String) async {
        let normalizedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedKey.isEmpty else {
            errorMessage = "Enter your license key."
            return
        }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        let requestGeneration = sessionGeneration

        do {
            let response = try await client.activate(key: normalizedKey, deviceID: deviceID)
            guard requestGeneration == sessionGeneration else { return }
            if let token = response.sessionToken {
                LicenseSecretStore.write(token, account: sessionTokenAccount)
            }
            LicenseSecretStore.write(normalizedKey, account: licenseKeyAccount)
            licenseKeyName = normalizedKey
            licenseExpiresAt = response.expiresAt
            isAuthorized = true
            isChecking = false
        } catch {
            guard requestGeneration == sessionGeneration else { return }
            errorMessage = error.localizedDescription
        }
    }

    func signOut() {
        sessionGeneration += 1
        LicenseSecretStore.delete(account: sessionTokenAccount)
        LicenseSecretStore.delete(account: licenseKeyAccount)
        licenseKeyName = nil
        licenseExpiresAt = nil
        errorMessage = nil
        isChecking = false
        isLoading = false
        isAuthorized = false
    }
}
