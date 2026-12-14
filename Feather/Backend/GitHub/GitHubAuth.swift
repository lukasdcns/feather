//
//  GitHubAuth.swift
//  Feather
//
//  GitHub personal access token, kept in the Keychain, and the single rule
//  deciding which requests receive it: https requests to api.github.com and
//  raw.githubusercontent.com only. The token value is never logged.
//

import Foundation

enum GitHubAuth {
	private static let _service = "Feather.GitHub"
	private static let _key = "token"
	/// Exact hosts, never a suffix: other *.githubusercontent.com hosts serve user content.
	private static let _allowedHosts: Set<String> = ["api.github.com", "raw.githubusercontent.com"]

	// MARK: Token

	static var token: String? {
		guard
			let data = KeychainStore.data(for: _key, service: _service),
			let token = String(data: data, encoding: .utf8),
			!token.isEmpty
		else {
			return nil
		}
		return token
	}

	static var hasToken: Bool { token != nil }

	static func setToken(_ token: String) {
		let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else { return }
		KeychainStore.set(Data(trimmed.utf8), for: _key, service: _service)
	}

	static func removeToken() {
		KeychainStore.remove(_key, service: _service)
	}

	// MARK: Requests

	/// Whether a request to this URL may carry the token.
	static func isAllowed(_ url: URL?) -> Bool {
		guard
			let url,
			url.scheme?.lowercased() == "https",
			let host = url.host?.lowercased()
		else {
			return false
		}
		return _allowedHosts.contains(host)
	}

	/// A release asset read through the API: /repos/<owner>/<repo>/releases/assets/<id>.
	static func isReleaseAsset(_ url: URL?) -> Bool {
		guard isAllowed(url), url?.host?.lowercased() == "api.github.com" else { return false }
		let parts = url?.path.split(separator: "/") ?? []
		return parts.count == 6
			&& parts[0] == "repos"
			&& parts[3] == "releases"
			&& parts[4] == "assets"
	}

	/// Adds the token to the request when its URL is allowed and a token exists.
	/// For a release asset, also asks for the binary content.
	static func authorize(_ request: URLRequest) -> URLRequest {
		guard isAllowed(request.url), let token else { return request }
		var request = request
		request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
		if isReleaseAsset(request.url) {
			request.setValue("application/octet-stream", forHTTPHeaderField: "Accept")
		}
		return request
	}

	/// For a redirect: drops the token, then adds it back only if the new host is allowed.
	static func reauthorize(_ request: URLRequest) -> URLRequest {
		var request = request
		request.setValue(nil, forHTTPHeaderField: "Authorization")
		return authorize(request)
	}
}
