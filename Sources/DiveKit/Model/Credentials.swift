import Foundation

/// Finds a Gemini API key without ever logging it.
/// Order: environment → Keychain → `agent.credentialsFile` default → `.env` next to the app
/// (or the file its OPENDIVE_CREDENTIALS_FILE points at).
public enum Credentials {
    static let names = ["GEMINI_API_KEY", "GOOGLE_API_KEY"]

    public static func geminiKey(searchFrom start: URL = Bundle.main.bundleURL) -> String? {
        let env = ProcessInfo.processInfo.environment
        for n in names { if let v = env[n], !v.isEmpty { return v } }
        if let key = savedKey() { return key }
        var files: [URL] = []
        if let path = UserDefaults.standard.string(forKey: "agent.credentialsFile") { files.append(URL(fileURLWithPath: path)) }
        // Walk up from the app bundle looking for a project .env.
        var dir = start.deletingLastPathComponent()
        for _ in 0..<4 {
            let dotenv = dir.appendingPathComponent(".env")
            if FileManager.default.fileExists(atPath: dotenv.path) {
                if let pointer = read(dotenv)["OPENDIVE_CREDENTIALS_FILE"] {
                    files.append(URL(fileURLWithPath: (pointer as NSString).expandingTildeInPath))
                }
                files.append(dotenv)
            }
            dir = dir.deletingLastPathComponent()
        }
        for file in files {
            let values = read(file)
            for n in names { if let v = values[n], !v.isEmpty { return v } }
        }
        return nil
    }

    public static func read(_ url: URL) -> [String: String] {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [:] }
        var out: [String: String] = [:]
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.hasPrefix("#"), let eq = line.firstIndex(of: "=") else { continue }
            var key = String(line[..<eq]).trimmingCharacters(in: .whitespaces)
            if key.hasPrefix("export ") { key = String(key.dropFirst(7)) }
            var value = String(line[line.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
            if value.count >= 2, let f = value.first, f == "\"" || f == "'", value.last == f { value = String(value.dropFirst().dropLast()) }
            out[key] = value
        }
        return out
    }
}

import Security

extension Credentials {
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "io.opendive.agent.gemini",
         kSecAttrAccount as String: "Gemini Live"]
    }

    static func savedKey() -> String? {
        var request = query
        request[kSecReturnData as String] = true
        var value: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &value) == errSecSuccess,
              let data = value as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public static func keySourceDescription(searchFrom start: URL = Bundle.main.bundleURL) -> String {
        let env = ProcessInfo.processInfo.environment
        for n in names { if let v = env[n], !v.isEmpty { return "Environment (\(n))" } }
        if savedKey() != nil { return "Saved in macOS Keychain" }
        if geminiKey(searchFrom: start) != nil { return "Loaded from .env file" }
        return "Not configured"
    }

    public static var hasSavedKeychainKey: Bool { savedKey() != nil }

    /// Verifies the active key against the Gemini API without ever returning or logging the key.
    public static func testKey(model: String) async -> (ok: Bool, latencyMs: Int, message: String) {
        guard let key = geminiKey() else {
            return (false, 0, "No Gemini API key configured.")
        }
        let cleanModel = model.hasPrefix("models/") ? String(model.dropFirst("models/".count)) : model
        guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(cleanModel)") else {
            return (false, 0, "Invalid model name.")
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 8
        req.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        let started = ProcessInfo.processInfo.systemUptime
        do {
            let (_, resp) = try await URLSession.shared.data(for: req)
            let ms = Int((ProcessInfo.processInfo.systemUptime - started) * 1000)
            guard let http = resp as? HTTPURLResponse else {
                return (false, ms, "Unexpected response from Gemini API.")
            }
            switch http.statusCode {
            case 200:
                return (true, ms, "\(cleanModel) ready (\(ms) ms)")
            case 401, 403:
                return (false, ms, "API key rejected (HTTP \(http.statusCode)).")
            case 404:
                return (false, ms, "Model '\(cleanModel)' not found for this key (HTTP 404).")
            case 429:
                return (false, ms, "Rate limited or quota exhausted (HTTP 429).")
            default:
                return (false, ms, "Gemini returned HTTP \(http.statusCode).")
            }
        } catch {
            let ms = Int((ProcessInfo.processInfo.systemUptime - started) * 1000)
            return (false, ms, "Network error: \(error.localizedDescription)")
        }
    }

    public static func saveKey(_ key: String?) throws {
        var status: OSStatus
        if let key {
            let cleaned = key.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty, !cleaned.contains(where: { $0.isWhitespace }) else {
                throw InputError("Enter a valid key without spaces.")
            }
            let attributes = [kSecValueData as String: Data(cleaned.utf8)]
            status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
            if status == errSecItemNotFound {
                var item = query
                item[kSecValueData as String] = Data(cleaned.utf8)
                status = SecItemAdd(item as CFDictionary, nil)
            }
        } else {
            status = SecItemDelete(query as CFDictionary)
            if status == errSecItemNotFound { return }
        }
        guard status == errSecSuccess else { throw InputError("Keychain operation failed (\(status)).") }
    }
}
