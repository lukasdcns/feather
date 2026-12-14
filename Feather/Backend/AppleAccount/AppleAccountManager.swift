//
//  AppleAccountManager.swift
//  Feather
//
//  Apple ID sign-in (with 2FA) and per-app certificate provisioning through PlumeKit,
//  so a free developer account can sign apps without importing files by hand.
//

#if !targetEnvironment(macCatalyst)
import Foundation
import UIKit
import PlumeKit
import IDeviceSwift
import OSLog
import NimbleExtensions

@MainActor
final class AppleAccountManager: ObservableObject {
	static let shared = AppleAccountManager()

	private enum Keys {
		static let session = "session"
		static let email = "feather.appleAccount.email"
		static let teamID = "feather.appleAccount.teamID"
		static let teamName = "feather.appleAccount.teamName"
		static let allowReset = "feather.appleAccount.allowCertificateReset"
		static let certificates = "feather.appleAccount.certificates"
	}

	@Published private(set) var email: String?
	@Published private(set) var teamID: String?
	@Published private(set) var teamName: String?
	@Published private(set) var teams: [PlumeTeam] = []
	/// Set while Apple waits for a 2FA code; the UI answers with `answerTwoFactor`.
	@Published private(set) var pendingTwoFactor: PlumeTwoFactorRequest?
	@Published var allowCertificateReset: Bool {
		didSet { UserDefaults.standard.set(allowCertificateReset, forKey: Keys.allowReset) }
	}

	private var _client: PlumeClient?
	private var _twoFactorContinuation: CheckedContinuation<PlumeTwoFactorReply, Never>?

	var isSignedIn: Bool { email != nil && teamID != nil }

	private init() {
		let defaults = UserDefaults.standard
		email = defaults.string(forKey: Keys.email)
		teamID = defaults.string(forKey: Keys.teamID)
		teamName = defaults.string(forKey: Keys.teamName)
		allowCertificateReset = defaults.bool(forKey: Keys.allowReset)
	}

	/// Anisette state and the signing key live here: it must persist across launches.
	private var _configDirectory: URL {
		let url = URL.applicationSupportDirectory.appendingPathComponent("Plume", isDirectory: true)
		try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
		return url
	}

	// MARK: Sign in

	func signIn(email: String, password: String) async throws {
		let client = try await PlumeClient.login(
			email: email,
			password: password,
			configDirectory: _configDirectory
		) { request in
			await AppleAccountManager.shared._askTwoFactor(request)
		}

		let teams = try await client.teams()
		guard let first = teams.first else {
			throw AppleAccountError.noTeam
		}

		if let data = try? JSONEncoder().encode(client.sessionInfo) {
			KeychainStore.set(data, for: Keys.session)
		}
		_client = client
		self.teams = teams
		self.email = email
		UserDefaults.standard.set(email, forKey: Keys.email)
		selectTeam(teams.first { $0.teamId == teamID } ?? first)
	}

	func selectTeam(_ team: PlumeTeam) {
		teamID = team.teamId
		teamName = team.name
		UserDefaults.standard.set(team.teamId, forKey: Keys.teamID)
		UserDefaults.standard.set(team.name, forKey: Keys.teamName)
	}

	func signOut() {
		_client = nil
		teams = []
		email = nil
		teamID = nil
		teamName = nil
		KeychainStore.remove(Keys.session)
		for key in [Keys.email, Keys.teamID, Keys.teamName, Keys.certificates] {
			UserDefaults.standard.removeObject(forKey: key)
		}
	}

	func answerTwoFactor(_ reply: PlumeTwoFactorReply) {
		pendingTwoFactor = nil
		_twoFactorContinuation?.resume(returning: reply)
		_twoFactorContinuation = nil
	}

	private func _askTwoFactor(_ request: PlumeTwoFactorRequest) async -> PlumeTwoFactorReply {
		// A previous prompt left open would block the login thread forever.
		_twoFactorContinuation?.resume(returning: .cancel)
		return await withCheckedContinuation { continuation in
			_twoFactorContinuation = continuation
			pendingTwoFactor = request
		}
	}

	/// The signed-in session, restored from the Keychain after a relaunch.
	private func _session() async throws -> PlumeClient {
		if let _client { return _client }
		guard
			let data = KeychainStore.data(for: Keys.session),
			let info = try? JSONDecoder().decode(PlumeSessionInfo.self, from: data)
		else {
			throw AppleAccountError.notSignedIn
		}
		do {
			let client = try await PlumeClient.restore(info, configDirectory: _configDirectory)
			_client = client
			return client
		} catch {
			Logger.misc.error("Apple ID session restore failed: \(error.localizedDescription)")
			throw AppleAccountError.sessionExpired
		}
	}

	// MARK: Certificates

	func listCertificates() async throws -> [PlumeCertificateInfo] {
		guard let teamID else { throw AppleAccountError.notSignedIn }
		return try await _session().certificates(teamId: teamID)
	}

	func revokeCertificate(_ certificate: PlumeCertificateInfo) async throws {
		guard let teamID else { throw AppleAccountError.notSignedIn }
		try await _session().revokeCertificate(teamId: teamID, serialNumber: certificate.serialNumber)
	}

	/// Who created a certificate, as Apple records it.
	nonisolated static func owner(of certificate: PlumeCertificateInfo) -> String {
		switch certificate.machineName {
		case "Feather"?: "Feather"
		case "AltStore"?: "AltStore / SideStore"
		case let name?: name
		case nil: "?"
		}
	}

	// MARK: Provisioning

	/// Bundle identifier the app gets when signed with this account: unique to the team,
	/// so it never clashes with the App Store app's identifier.
	func bundleIdentifier(for base: String) -> String {
		guard let teamID, !base.hasSuffix(".\(teamID)") else { return base }
		return "\(base).\(teamID)"
	}

	/// Returns a certificate valid for `bundleIdentifier` on this device: the one made
	/// earlier if it has more than `minimumValidity` left (a day by default), otherwise
	/// a new one from Apple.
	func certificate(
		for app: AppInfoPresentable,
		bundleIdentifier: String,
		appName: String,
		minimumValidity: TimeInterval = 24 * 60 * 60
	) async throws -> CertificatePair {
		guard let teamID else { throw AppleAccountError.notSignedIn }

		var stored = UserDefaults.standard.dictionary(forKey: Keys.certificates) as? [String: String] ?? [:]
		let existing = stored[bundleIdentifier].flatMap { uuid in
			Storage.shared.getAllCertificates().first { $0.uuid == uuid }
		}
		if
			let existing,
			!existing.revoked,
			let expiration = existing.expiration,
			expiration > Date().addingTimeInterval(minimumValidity)
		{
			return existing
		}

		let client = try await _session()
		// May open a tunnel to the device: keep it off the main thread.
		let udid = try await Task.detached { try DevicePairing.udid() }.value

		let outputDirectory = FileManager.default.temporaryDirectory
			.appendingPathComponent("FeatherProvision_\(UUID().uuidString)", isDirectory: true)
		try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: outputDirectory) }

		let executableURL = Storage.shared.getAppDirectory(for: app).flatMap { Bundle(url: $0)?.executableURL }

		let result: PlumeProvisionResult
		do {
			result = try await client.provision(PlumeProvisionRequest(
				teamId: teamID,
				bundleId: bundleIdentifier,
				appName: appName,
				executableURL: executableURL,
				deviceUDID: udid,
				deviceName: UIDevice.current.name,
				outputDirectory: outputDirectory,
				allowCertificateReset: allowCertificateReset,
				isRefresh: existing != nil
			))
		} catch let error as PlumeError {
			if let certificates = error.certificateLimit {
				throw AppleAccountError.certificateLimit(certificates)
			}
			throw error
		}

		let pair = try _importCertificate(result, nickname: appName)

		if let existing {
			_deleteKeepingSelection(existing)
		}
		stored[bundleIdentifier] = pair.uuid
		UserDefaults.standard.set(stored, forKey: Keys.certificates)
		return pair
	}

	/// Copies the provisioned files into Feather's secure certificate storage.
	private func _importCertificate(_ result: PlumeProvisionResult, nickname: String) throws -> CertificatePair {
		let uuid = UUID().uuidString
		// The p12 has no password: keep it out of Documents (file sharing), protected at rest.
		let directory = try FileManager.default.createSecureCertificateDirectory(uuid)
		try FileManager.default.copyItem(at: result.certificateURL, to: directory.appendingPathComponent("certificate.p12"))
		try FileManager.default.copyItem(at: result.profileURL, to: directory.appendingPathComponent("profile.mobileprovision"))
		try FileManager.default.protectCompletely(directory)

		let decoded = CertificateReader(directory.appendingPathComponent("profile.mobileprovision")).decoded

		_keepingSelection {
			Storage.shared.addCertificate(
				uuid: uuid,
				password: "",
				nickname: "\(nickname) (Apple ID)",
				ppq: decoded?.PPQCheck ?? false,
				expiration: decoded?.ExpirationDate ?? result.expirationDate
			) { _ in }
		}

		guard let pair = Storage.shared.getAllCertificates().first(where: { $0.uuid == uuid }) else {
			throw AppleAccountError.importFailed
		}
		return pair
	}

	private func _deleteKeepingSelection(_ cert: CertificatePair) {
		_keepingSelection { Storage.shared.deleteCertificate(for: cert) }
	}

	/// Feather stores the selected certificate as an index: keep it on the same
	/// certificate when the list changes.
	private func _keepingSelection(_ change: () -> Void) {
		let key = "feather.selectedCert"
		let before = Storage.shared.getAllCertificates()
		let index = UserDefaults.standard.integer(forKey: key)
		let selectedUUID = before.indices.contains(index) ? before[index].uuid : nil

		change()

		if
			let selectedUUID,
			let newIndex = Storage.shared.getAllCertificates().firstIndex(where: { $0.uuid == selectedUUID })
		{
			UserDefaults.standard.set(newIndex, forKey: key)
		}
	}

}

enum AppleAccountError: LocalizedError {
	case notSignedIn
	case sessionExpired
	case noTeam
	case missingUDID
	case importFailed
	case certificateLimit([PlumeCertificateInfo])

	var errorDescription: String? {
		switch self {
		case .notSignedIn:
			.localized("Sign in with your Apple ID in Settings first.")
		case .sessionExpired:
			.localized("Your Apple ID session expired. Sign in again in Settings.")
		case .noTeam:
			.localized("This Apple ID has no developer team.")
		case .missingUDID:
			.localized("Feather could not read the iPhone UDID. Turn on LocalDevVPN, check the pairing file in Settings, Installation, then try again.")
		case .importFailed:
			.localized("The certificate could not be saved.")
		case .certificateLimit(let certificates):
			Self._limitMessage(certificates)
		}
	}
}

extension AppleAccountError {
	/// Lists the account's certificates and says what to do, without revoking anything
	/// that does not belong to Feather.
	fileprivate static func _limitMessage(_ certificates: [PlumeCertificateInfo]) -> String {
		let lines = certificates.map { "• " + AppleAccountManager.owner(of: $0) }
		let advice: String = if certificates.contains(where: \.isFeather) {
			.localized("Turn on Allow Certificate Reset in Settings, Apple ID: Feather will revoke only its own old certificate.")
		} else {
			.localized("None of them belongs to Feather, so Feather revokes nothing by itself. In Settings, Apple ID, Account Certificates, revoke one you no longer use.")
		}
		return .localized("Your Apple ID has no certificate left. Existing certificates:") + "\n" + lines.joined(separator: "\n") + "\n\n" + advice
	}
}
#endif
