//
//  GitHubOAuth.swift
//  Feather
//
//  Sign in to GitHub with the device flow of the owner's GitHub App:
//  ask for a code, wait for the user to enter it on github.com, then keep
//  the session. No client secret: a device-flow token does not need one.
//  The tokens are never logged.
//

import Foundation
import OSLog

extension Notification.Name {
	/// Posted on the main queue when the GitHub session is created, renewed or erased.
	static let gitHubSessionDidChange = Notification.Name("Feather.gitHubSessionDidChange")
}

actor GitHubOAuth {
	static let shared = GitHubOAuth()

	/// The public Client ID of the owner's GitHub App (not a secret).
	static let clientID = "Iv23lijWyWOZ3PeKt2mn"

	private static let _deviceCodeURL = URL(string: "https://github.com/login/device/code")!
	private static let _tokenURL = URL(string: "https://github.com/login/oauth/access_token")!
	private static let _userURL = URL(string: "https://api.github.com/user")!

	// MARK: Types

	struct DeviceCode: Sendable {
		let deviceCode: String
		let userCode: String
		let verificationURI: URL
		let expiresIn: Int
		let interval: Int
	}

	enum SignInError: LocalizedError {
		case denied
		case expired
		case deviceFlowDisabled
		case refused(String)
		case invalidResponse

		var errorDescription: String? {
			switch self {
			case .denied:
				return .localized("Access was denied on GitHub.")
			case .expired:
				return .localized("The code expired.")
			case .deviceFlowDisabled:
				return .localized("The device flow is not enabled for this GitHub App.")
			case .refused(let code):
				return .localized("GitHub refused the sign-in (%@).", arguments: code)
			case .invalidResponse:
				return .localized("GitHub sent an unexpected response.")
			}
		}
	}

	private struct _DeviceCodeResponse: Decodable {
		let deviceCode: String
		let userCode: String
		let verificationUri: String
		let expiresIn: Int
		let interval: Int
	}

	private struct _TokenResponse: Decodable {
		let accessToken: String?
		let expiresIn: Int?
		let refreshToken: String?
		let refreshTokenExpiresIn: Int?
		let error: String?
		let interval: Int?
	}

	private struct _User: Decodable {
		let login: String
	}

	// MARK: Device flow

	/// Asks GitHub for a code to enter on github.com/login/device.
	func startDeviceFlow() async throws -> DeviceCode {
		let data = try await _post(Self._deviceCodeURL, ["client_id": Self.clientID])
		guard let response = try? Self._decoder.decode(_DeviceCodeResponse.self, from: data) else {
			if let error = try? Self._decoder.decode(_TokenResponse.self, from: data).error {
				throw error == "device_flow_disabled" ? SignInError.deviceFlowDisabled : SignInError.refused(error)
			}
			throw SignInError.invalidResponse
		}
		guard let uri = URL(string: response.verificationUri) else { throw SignInError.invalidResponse }
		return DeviceCode(
			deviceCode: response.deviceCode,
			userCode: response.userCode,
			verificationURI: uri,
			expiresIn: response.expiresIn,
			interval: response.interval
		)
	}

	/// Waits for the user to authorize the code, never faster than the interval GitHub sets,
	/// then reads the account login and saves the session.
	/// Throws `CancellationError` when the calling task is cancelled.
	func poll(_ code: DeviceCode) async throws -> GitHubSession {
		let deadline = Date().addingTimeInterval(TimeInterval(code.expiresIn))
		var interval = code.interval

		while true {
			try await Task.sleep(nanoseconds: UInt64(interval) * 1_000_000_000)
			guard Date() < deadline else { throw SignInError.expired }

			let data: Data
			do {
				data = try await _post(Self._tokenURL, [
					"client_id": Self.clientID,
					"device_code": code.deviceCode,
					"grant_type": "urn:ietf:params:oauth:grant-type:device_code",
				])
			} catch let error as URLError where Self._isTransient(error) {
				// iOS drops requests in flight while Feather is in the background (the user
				// is on github.com in Safari): ask again at the next interval.
				continue
			}
			guard let response = try? Self._decoder.decode(_TokenResponse.self, from: data) else {
				throw SignInError.invalidResponse
			}

			#if DEBUG
			Logger.misc.debug("GitHub sign-in poll: \(response.error ?? "authorized", privacy: .public)")
			#endif
			switch response.error {
			case nil:
				let session = try await _withRetries { try await self._session(from: response, login: nil) }
				session.save()
				Self.needsReconnect = false
				Self._postChange()
				return session
			case "authorization_pending":
				continue
			case "slow_down":
				interval = response.interval ?? (interval + 5)
			case "expired_token":
				throw SignInError.expired
			case "access_denied":
				throw SignInError.denied
			case "device_flow_disabled":
				throw SignInError.deviceFlowDisabled
			case let error?:
				throw SignInError.refused(error)
			}
		}
	}

	// MARK: Refresh

	/// Renew the access when it expires within this delay.
	private static let _refreshMargin: TimeInterval = 30 * 60

	/// The renewal in progress. The actor is reentrant across `await`, so this
	/// task, not the actor alone, keeps a single renewal at a time: a refresh
	/// token works once, two renewals at once would sign the user out.
	private var _refreshTask: Task<Void, Never>?

	/// Renews the access when it expires within 30 minutes. A refusal from GitHub
	/// erases the session and asks to sign in again; a network error keeps it
	/// for the next attempt.
	func refreshIfNeeded() async {
		if let task = _refreshTask {
			await task.value
			return
		}
		guard
			let session = GitHubSession.load(),
			session.accessExpiry.timeIntervalSinceNow < Self._refreshMargin
		else {
			return
		}

		let task = Task { await _refresh(session) }
		_refreshTask = task
		await task.value
		_refreshTask = nil
	}

	private func _refresh(_ session: GitHubSession) async {
		guard !session.refreshToken.isEmpty, session.refreshExpiry > Date() else {
			_requireReconnect()
			return
		}

		let data: Data
		do {
			data = try await _post(Self._tokenURL, [
				"client_id": Self.clientID,
				"grant_type": "refresh_token",
				"refresh_token": session.refreshToken,
			])
		} catch {
			return // network error: keep the session
		}
		guard let response = try? Self._decoder.decode(_TokenResponse.self, from: data) else {
			return // not an OAuth answer (outage page...): keep the session
		}
		// Signed out or signed in again while the request was in flight: drop this answer.
		guard GitHubSession.load()?.refreshToken == session.refreshToken else { return }

		guard response.error == nil, let renewed = try? await _session(from: response, login: session.login) else {
			_requireReconnect()
			return
		}
		renewed.save()
		Self._postChange()
	}

	private func _requireReconnect() {
		GitHubSession.remove()
		Self.needsReconnect = true
		Self._postChange()
	}

	/// Erases the session from this device. The authorization stays on github.com.
	func signOut() {
		GitHubSession.remove()
		Self.needsReconnect = false
		Self._postChange()
	}

	// MARK: State

	private static let _needsReconnectKey = "Feather.GitHub.needsReconnect"

	/// Set when GitHub refused to renew the session: the user has to sign in again.
	nonisolated static var needsReconnect: Bool {
		get { UserDefaults.standard.bool(forKey: _needsReconnectKey) }
		set { UserDefaults.standard.set(newValue, forKey: _needsReconnectKey) }
	}

	private static func _postChange() {
		DispatchQueue.main.async {
			NotificationCenter.default.post(name: .gitHubSessionDidChange, object: nil)
		}
	}

	// MARK: Helpers

	private static let _decoder: JSONDecoder = {
		let decoder = JSONDecoder()
		decoder.keyDecodingStrategy = .convertFromSnakeCase
		return decoder
	}()

	/// Builds a session from a successful token response. Reads the login from
	/// GitHub when it is not known yet (a new sign-in).
	private func _session(from response: _TokenResponse, login: String?) async throws -> GitHubSession {
		guard let accessToken = response.accessToken, !accessToken.isEmpty else {
			throw SignInError.invalidResponse
		}
		let now = Date()
		// An app with expiring tokens turned off sends neither an expiry nor a refresh token.
		let accessExpiry = response.expiresIn.map { now.addingTimeInterval(TimeInterval($0)) } ?? .distantFuture
		let refreshExpiry = response.refreshTokenExpiresIn.map { now.addingTimeInterval(TimeInterval($0)) } ?? .distantFuture
		let resolvedLogin: String
		if let login {
			resolvedLogin = login
		} else {
			resolvedLogin = try await _login(accessToken)
		}
		return GitHubSession(
			accessToken: accessToken,
			accessExpiry: accessExpiry,
			refreshToken: response.refreshToken ?? "",
			refreshExpiry: refreshExpiry,
			login: resolvedLogin
		)
	}

	private func _login(_ accessToken: String) async throws -> String {
		var request = URLRequest(url: Self._userURL)
		request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
		request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
		let (data, response) = try await URLSession.shared.data(for: request)
		guard
			(response as? HTTPURLResponse)?.statusCode == 200,
			let user = try? Self._decoder.decode(_User.self, from: data)
		else {
			throw SignInError.invalidResponse
		}
		return user.login
	}

	/// Network failures worth trying again: the connection dropped, timed out or is
	/// briefly offline, as when iOS suspends Feather during a request.
	private static func _isTransient(_ error: URLError) -> Bool {
		[.networkConnectionLost, .timedOut, .notConnectedToInternet, .cannotConnectToHost, .dnsLookupFailed]
			.contains(error.code)
	}

	/// Runs `body`, trying again up to twice, a second apart, on a transient network failure.
	private func _withRetries<T>(_ body: () async throws -> T) async throws -> T {
		var attempt = 0
		while true {
			do {
				return try await body()
			} catch let error as URLError where Self._isTransient(error) && attempt < 2 {
				attempt += 1
				try await Task.sleep(nanoseconds: 1_000_000_000)
			}
		}
	}

	/// A form-encoded POST that asks for a JSON answer.
	private func _post(_ url: URL, _ parameters: [String: String]) async throws -> Data {
		var components = URLComponents()
		components.queryItems = parameters.map { URLQueryItem(name: $0.key, value: $0.value) }

		var request = URLRequest(url: url)
		request.httpMethod = "POST"
		request.setValue("application/json", forHTTPHeaderField: "Accept")
		request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
		request.httpBody = components.percentEncodedQuery.map { Data($0.utf8) }

		let (data, _) = try await URLSession.shared.data(for: request)
		return data
	}
}
