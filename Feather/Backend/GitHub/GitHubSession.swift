//
//  GitHubSession.swift
//  Feather
//
//  The GitHub sign-in kept on this device: access token, refresh token, their
//  expiry dates and the account login, stored as JSON in the Keychain
//  (not synced). The tokens are never logged.
//

import Foundation

struct GitHubSession: Codable {
	var accessToken: String
	var accessExpiry: Date
	var refreshToken: String
	var refreshExpiry: Date
	var login: String

	private static let _service = "Feather.GitHub"
	private static let _key = "session"

	static func load() -> GitHubSession? {
		guard let data = KeychainStore.data(for: _key, service: _service) else { return nil }
		return try? JSONDecoder().decode(GitHubSession.self, from: data)
	}

	func save() {
		guard let data = try? JSONEncoder().encode(self) else { return }
		KeychainStore.set(data, for: Self._key, service: Self._service)
	}

	static func remove() {
		KeychainStore.remove(_key, service: _service)
	}
}
