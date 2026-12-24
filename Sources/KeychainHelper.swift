// SPDX-FileCopyrightText: 2026 The ntfy-macos contributors
// SPDX-License-Identifier: MIT

import Foundation
import Security

enum KeychainError: Error {
    case invalidData
    case itemNotFound
    case duplicateItem
    case unexpectedStatus(OSStatus)
}

/// The Security framework calls KeychainHelper makes. Tests replace them to reach
/// the error paths, which a working Keychain never takes.
struct KeychainAPI: Sendable {
    var update: @Sendable (_ query: CFDictionary, _ attributes: CFDictionary) -> OSStatus = { SecItemUpdate($0, $1) }
    var add: @Sendable (_ attributes: CFDictionary) -> OSStatus = { SecItemAdd($0, nil) }
    var copyMatching: @Sendable (_ query: CFDictionary) -> (status: OSStatus, result: AnyObject?) = { query in
        var result: AnyObject?
        let status = SecItemCopyMatching(query, &result)
        return (status, result)
    }
    var delete: @Sendable (_ query: CFDictionary) -> OSStatus = { SecItemDelete($0) }

    static let system = KeychainAPI()
}

struct KeychainHelper {
    private static let service = "com.ntfy-macos.auth"

    /// Stores an authentication token in the Keychain for a given server URL.
    /// This function performs an "upsert": it updates the token if it exists, or adds it if it doesn't.
    static func saveToken(_ token: String, forServer server: String, api: KeychainAPI = .system) throws {
        let tokenData = Data(token.utf8)

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: server,
        ]

        // First, try to update an existing item
        let attributes: [String: Any] = [kSecValueData as String: tokenData]
        let status = api.update(query as CFDictionary, attributes as CFDictionary)

        switch status {
        case errSecSuccess:
            // Update successful
            return
        case errSecItemNotFound:
            // Item not found, so add it
            var addQuery = query
            addQuery[kSecValueData as String] = tokenData
            let addStatus = api.add(addQuery as CFDictionary)
            if addStatus != errSecSuccess {
                throw KeychainError.unexpectedStatus(addStatus)
            }
        default:
            // Another error occurred during update
            throw KeychainError.unexpectedStatus(status)
        }
    }

    /// Retrieves an authentication token from the Keychain for a given server URL
    static func getToken(forServer server: String, api: KeychainAPI = .system) throws -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: server,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]

        let (status, result) = api.copyMatching(query as CFDictionary)

        guard status == errSecSuccess else {
            if status == errSecItemNotFound {
                throw KeychainError.itemNotFound
            }
            throw KeychainError.unexpectedStatus(status)
        }

        guard let tokenData = result as? Data,
            let token = String(data: tokenData, encoding: .utf8)
        else {
            throw KeychainError.invalidData
        }

        return token
    }

    /// Deletes the authentication token for a given server URL
    static func deleteToken(forServer server: String, api: KeychainAPI = .system) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: server,
        ]

        let status = api.delete(query as CFDictionary)

        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError.unexpectedStatus(status)
        }
    }

    /// Lists all server URLs that have tokens stored in Keychain
    static func listServers(api: KeychainAPI = .system) throws -> [String] {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll,
        ]

        let (status, result) = api.copyMatching(query as CFDictionary)

        if status == errSecItemNotFound {
            return []
        }

        guard status == errSecSuccess else {
            throw KeychainError.unexpectedStatus(status)
        }

        guard let items = result as? [[String: Any]] else {
            return []
        }

        return items.compactMap { $0[kSecAttrAccount as String] as? String }
    }
}
