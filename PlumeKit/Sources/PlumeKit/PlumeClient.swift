//
//  PlumeClient.swift
//  PlumeKit
//
//  Swift API over plume_ffi: Apple ID sign-in, 2FA, teams and provisioning
//  (certificate + profile) for sideloading with a free or paid developer account.
//

import Foundation
import PlumeFFI

// MARK: - Models

public struct PlumeSessionInfo: Codable, Sendable {
	/// Store both in the Keychain to restore the session without the password.
	public let adsid: String
	public let token: String
}

public struct PlumeTeam: Decodable, Sendable, Identifiable {
	public let teamId: String
	public let name: String
	public let type: String
	public var id: String { teamId }
}

public struct PlumeTwoFactorRequest: Decodable, Sendable {
	public enum Method: String, Decodable, Sendable {
		case device, sms
	}
	public struct Phone: Decodable, Sendable, Identifiable {
		public let id: UInt32
		public let number: String
	}
	/// Where Apple sent the code: the account's trusted devices, or by SMS.
	public let method: Method
	public let phones: [Phone]
}

public enum PlumeTwoFactorReply: Sendable {
	case code(String)
	/// Ask Apple to send a code by SMS to this phone instead.
	case sendSMS(phoneID: UInt32)
	case cancel
}

public struct PlumeProvisionRequest: Encodable, Sendable {
	public var teamId: String
	public var bundleId: String
	public var appName: String
	public var executablePath: String?
	public var deviceUdid: String
	public var deviceName: String
	public var outputDir: String
	/// Free accounts hold few certificates: allow revoking an old one. This stops
	/// the apps signed with it, including other sideloading tools.
	public var allowCertificateReset: Bool
	public var isRefresh: Bool

	public init(
		teamId: String,
		bundleId: String,
		appName: String,
		executableURL: URL? = nil,
		deviceUDID: String,
		deviceName: String,
		outputDirectory: URL,
		allowCertificateReset: Bool = false,
		isRefresh: Bool = false
	) {
		self.teamId = teamId
		self.bundleId = bundleId
		self.appName = appName
		self.executablePath = executableURL?.path
		self.deviceUdid = deviceUDID
		self.deviceName = deviceName
		self.outputDir = outputDirectory.path
		self.allowCertificateReset = allowCertificateReset
		self.isRefresh = isRefresh
	}
}

public struct PlumeProvisionResult: Decodable, Sendable {
	public let p12Path: String
	public let profilePath: String
	public let bundleId: String
	/// Unix time when the provisioning profile expires (7 days on a free account).
	public let expiration: TimeInterval
	public let newCertificate: Bool

	public var certificateURL: URL { URL(fileURLWithPath: p12Path) }
	public var profileURL: URL { URL(fileURLWithPath: profilePath) }
	public var expirationDate: Date { Date(timeIntervalSince1970: expiration) }
}

public struct PlumeError: LocalizedError, Sendable {
	public let message: String
	public var errorDescription: String? { message }

	private static let _limitPrefix = "certificate_limit:"

	/// Set when the account has no certificate left and none could be revoked safely:
	/// the certificates that exist, so the user can choose one to revoke.
	public var certificateLimit: [PlumeCertificateInfo]? {
		guard message.hasPrefix(Self._limitPrefix) else { return nil }
		let json = Data(message.dropFirst(Self._limitPrefix.count).utf8)
		let decoder = JSONDecoder()
		decoder.keyDecodingStrategy = .convertFromSnakeCase
		return try? decoder.decode([PlumeCertificateInfo].self, from: json)
	}
}

public struct PlumeCertificateInfo: Decodable, Sendable, Identifiable {
	public let name: String
	public let serialNumber: String
	/// The Mac's name for Xcode, "AltStore" for AltStore and SideStore, "Feather" for this app.
	public let machineName: String?
	/// Unix time.
	public let expiration: TimeInterval
	public let isFeather: Bool

	public var id: String { serialNumber }
	public var expirationDate: Date { Date(timeIntervalSince1970: expiration) }
}

// MARK: - Client

/// A signed-in developer session. Every call runs off the main thread.
public final class PlumeClient: @unchecked Sendable {
	public typealias TwoFactorHandler = @Sendable (PlumeTwoFactorRequest) async -> PlumeTwoFactorReply

	public let sessionInfo: PlumeSessionInfo
	private let _session: OpaquePointer
	private let _configDirectory: URL

	private init(session: OpaquePointer, info: PlumeSessionInfo, configDirectory: URL) {
		self._session = session
		self.sessionInfo = info
		self._configDirectory = configDirectory
	}

	deinit {
		plume_session_free(_session)
	}

	/// Signs in with an Apple ID. `twoFactor` is called when Apple asks for a code.
	/// `configDirectory` must be writable and persistent (anisette state, signing key).
	public static func login(
		email: String,
		password: String,
		configDirectory: URL,
		twoFactor: @escaping TwoFactorHandler
	) async throws -> PlumeClient {
		let params: [String: String] = [
			"email": email,
			"password": password,
			"config_dir": configDirectory.path,
		]
		let box = TwoFactorBox(handler: twoFactor)
		return try await _run { () -> PlumeClient in
			let ctx = Unmanaged.passRetained(box).toOpaque()
			defer { Unmanaged<TwoFactorBox>.fromOpaque(ctx).release() }

			var session: OpaquePointer?
			let info: PlumeSessionInfo = try _call(params) { json in
				plume_login(json, _twoFactorTrampoline, ctx, &session)
			}
			guard let session else { throw PlumeError(message: "No session returned") }
			return PlumeClient(session: session, info: info, configDirectory: configDirectory)
		}
	}

	/// Restores a session from stored credentials. Throws if Apple expired the token.
	public static func restore(_ info: PlumeSessionInfo, configDirectory: URL) async throws -> PlumeClient {
		let params: [String: String] = [
			"adsid": info.adsid,
			"token": info.token,
			"config_dir": configDirectory.path,
		]
		return try await _run { () -> PlumeClient in
			var session: OpaquePointer?
			let info: PlumeSessionInfo = try _call(params) { json in
				plume_session_restore(json, &session)
			}
			guard let session else { throw PlumeError(message: "No session returned") }
			return PlumeClient(session: session, info: info, configDirectory: configDirectory)
		}
	}

	public func teams() async throws -> [PlumeTeam] {
		try await Self._run { [self] in
			try Self._decode(plume_list_teams(_session))
		}
	}

	/// The team's development certificates, whatever tool created them.
	public func certificates(teamId: String) async throws -> [PlumeCertificateInfo] {
		try await Self._run { [self] in
			try Self._call(["team_id": teamId]) { json in plume_list_certificates(_session, json) }
		}
	}

	/// Revokes a certificate: every app signed with it stops opening.
	public func revokeCertificate(teamId: String, serialNumber: String) async throws {
		let _: Bool = try await Self._run { [self] in
			try Self._call(["team_id": teamId, "serial_number": serialNumber]) { json in
				plume_revoke_certificate(_session, json)
			}
		}
	}

	/// Registers the device and App ID, gets the certificate and downloads the profile.
	/// Writes `certificate.p12` (no password) and `profile.mobileprovision`.
	public func provision(_ request: PlumeProvisionRequest) async throws -> PlumeProvisionResult {
		var payload = try Self._jsonObject(request)
		payload["config_dir"] = _configDirectory.path
		return try await Self._run { [self] in
			try Self._call(payload) { json in plume_provision(_session, json) }
		}
	}
}

// MARK: - Plumbing

extension PlumeClient {
	private struct Envelope<T: Decodable>: Decodable {
		let ok: Bool
		let data: T?
		let error: String?
	}

	private static let _decoder: JSONDecoder = {
		let d = JSONDecoder()
		d.keyDecodingStrategy = .convertFromSnakeCase
		return d
	}()

	private static let _encoder: JSONEncoder = {
		let e = JSONEncoder()
		e.keyEncodingStrategy = .convertToSnakeCase
		return e
	}()

	/// The FFI blocks (network, and the 2FA prompt), so it runs on a GCD thread rather
	/// than on the Swift concurrency pool.
	private static func _run<T>(_ work: @escaping () throws -> T) async throws -> T {
		try await withCheckedThrowingContinuation { continuation in
			DispatchQueue.global(qos: .userInitiated).async {
				continuation.resume(with: Result { try work() })
			}
		}
	}

	private static func _jsonObject<T: Encodable>(_ value: T) throws -> [String: Any] {
		let data = try _encoder.encode(value)
		return (try JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
	}

	private static func _call<T: Decodable>(
		_ params: Any,
		_ body: (UnsafePointer<CChar>) -> UnsafeMutablePointer<CChar>
	) throws -> T {
		let data = try JSONSerialization.data(withJSONObject: params)
		let json = String(decoding: data, as: UTF8.self)
		let result = json.withCString { body($0) }
		return try _decode(result)
	}

	private static func _decode<T: Decodable>(_ raw: UnsafeMutablePointer<CChar>) throws -> T {
		defer { plume_string_free(raw) }
		let envelope = try _decoder.decode(Envelope<T>.self, from: Data(String(cString: raw).utf8))
		guard envelope.ok, let value = envelope.data else {
			throw PlumeError(message: envelope.error ?? "Unknown error")
		}
		return value
	}
}

/// Holds the async 2FA handler while Rust may call back into it.
private final class TwoFactorBox: @unchecked Sendable {
	let handler: PlumeClient.TwoFactorHandler
	init(handler: @escaping PlumeClient.TwoFactorHandler) { self.handler = handler }
}

/// Called by Rust on the GCD thread running `plume_login`: blocks it until the user
/// answers, while the handler runs on the Swift concurrency pool.
private let _twoFactorTrampoline: PlumeTwoFactorCallback = { ctx, requestJSON in
	guard let ctx else { return nil }
	let box = Unmanaged<TwoFactorBox>.fromOpaque(ctx).takeUnretainedValue()
	let decoder = JSONDecoder()
	guard let request = try? decoder.decode(
		PlumeTwoFactorRequest.self,
		from: Data(String(cString: requestJSON).utf8)
	) else { return nil }

	let semaphore = DispatchSemaphore(value: 0)
	nonisolated(unsafe) var reply: PlumeTwoFactorReply = .cancel
	Task.detached {
		reply = await box.handler(request)
		semaphore.signal()
	}
	semaphore.wait()

	switch reply {
	case .code(let code):
		let payload = (try? JSONSerialization.data(withJSONObject: ["code": code])) ?? Data()
		return strdup(String(decoding: payload, as: UTF8.self))
	case .sendSMS(let id):
		return strdup("{\"sms\":\(id)}")
	case .cancel:
		return nil
	}
}
