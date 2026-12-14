//
//  SelfRenewal.swift
//  Feather
//
//  Feather renews its own 7-day signature from the iPhone: it signs a copy of itself
//  with the Apple ID, keeping its exact bundle identifier, then installs it over itself.
//

#if !targetEnvironment(macCatalyst)
import Foundation
import UIKit
import CoreData
import UserNotifications
import IDeviceSwift
import OSLog
import NimbleExtensions

@MainActor
final class SelfRenewal: ObservableObject {
	static let shared = SelfRenewal()

	enum Step: Equatable {
		case idle
		case certificate
		case signing
		case installing
	}

	private enum Keys {
		static let leftovers = "feather.selfRenewal.leftovers"
		static let notifiedExpiration = "feather.selfRenewal.notifiedExpiration"
	}

	static let reminderIdentifier = "feather.selfRenewal.reminder"
	static let openURL = URL(string: "feather://apple-account")!

	/// When the installed Feather stops opening, from its embedded profile.
	@Published private(set) var expiration: Date?
	/// Team that signed the installed Feather.
	@Published private(set) var teamID: String?
	@Published private(set) var step: Step = .idle
	@Published var errorMessage: String?
	/// `nil` until the notification settings are read.
	@Published private(set) var remindersAllowed: Bool?

	var isRenewing: Bool { step != .idle }

	private init() {
		reload()
	}

	// MARK: Expiration

	/// Reads the profile embedded in the running Feather.
	func reload() {
		let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision")
		let decoded = url.flatMap { CertificateReader($0).decoded }
		expiration = decoded?.ExpirationDate
		teamID = decoded?.TeamIdentifier.first
	}

	/// Run once per launch: the new Feather reads its new profile, and copies left by a
	/// renewal that replaced the app before it could clean up are removed.
	func launch() {
		reload()
		_removeLeftovers()
		scheduleReminder()
	}

	// MARK: Checks

	/// Why a renewal cannot succeed right now, or `nil`.
	func blocker() -> String? {
		let account = AppleAccountManager.shared
		guard account.isSignedIn else {
			return .localized("Sign in with your Apple ID first.")
		}
		guard UserDefaults.standard.integer(forKey: "Feather.installationMethod") == 1 else {
			return .localized("Renewing Feather needs the IDevice installation method and LocalDevVPN. Choose it in Settings, Installation.")
		}
		if let problem = DevicePairing.problem {
			return problem
		}
		guard expiration != nil, let teamID else {
			return .localized("Feather has no provisioning profile, so it cannot renew itself. Install it again with Xcode.")
		}
		guard teamID == account.teamID else {
			return .localized("Feather was signed by team %@. Select this team in your Apple ID account, otherwise Feather cannot keep its identifier.", arguments: teamID)
		}
		return nil
	}

	// MARK: Renewal

	func renew() {
		guard !isRenewing else { return }
		if let blocker = blocker() {
			errorMessage = blocker
			return
		}
		guard let bundleIdentifier = Bundle.main.bundleIdentifier else { return }

		step = .certificate
		Task {
			var imported: Imported?
			var signed: Signed?
			do {
				let app = try await _importSelf()
				imported = app

				// The renewal must add days: a stored certificate close to expiry would not.
				let certificate = try await AppleAccountManager.shared.certificate(
					for: app,
					bundleIdentifier: bundleIdentifier,
					appName: Bundle.main.name,
					minimumValidity: 3 * 24 * 60 * 60
				)

				step = .signing
				// Plain options: the user's tweaks, PPQ or file removal must not touch Feather.
				var options = Options.defaultOptions
				options.appIdentifier = bundleIdentifier
				options.signingOption = .default
				let start = Date()
				try await _sign(app, options: options, certificate: certificate)
				signed = _latestSigned(identifier: bundleIdentifier, since: start)
				guard let signed else { throw SigningFileHandlerError.appNotFound }
				_rememberLeftover(signed.uuid)

				step = .installing
				try await _install(signed)
				// Usually iOS replaces Feather before this line: the next launch shows the result.
				reload()
				scheduleReminder()
			} catch {
				let app: AppInfoPresentable? = signed ?? imported
				errorMessage = await Task.detached {
					app.map { InstallProblem.explain(error, app: $0) } ?? error.localizedDescription
				}.value
			}
			if let signed { _delete(signed) }
			if let imported { _delete(imported) }
			step = .idle
		}
	}

	/// Copies the running Feather into the imported apps, as signing works on stored apps.
	private func _importSelf() async throws -> Imported {
		let uuid = UUID().uuidString
		_rememberLeftover(uuid)
		let source = Bundle.main.bundleURL
		let destination = FileManager.default.unsigned(uuid).appendingPathComponent(source.lastPathComponent)
		try await Task.detached {
			try FileManager.default.createDirectory(
				at: destination.deletingLastPathComponent(),
				withIntermediateDirectories: true
			)
			try FileManager.default.copyItem(at: source, to: destination)
		}.value

		Storage.shared.addImported(
			uuid: uuid,
			appName: Bundle.main.name,
			appIdentifier: Bundle.main.bundleIdentifier,
			appVersion: Bundle.main.version,
			appIcon: Bundle.main.iconFileName
		) { _ in }

		let request: NSFetchRequest<Imported> = Imported.fetchRequest()
		request.predicate = NSPredicate(format: "uuid == %@", uuid)
		guard let app = try Storage.shared.context.fetch(request).first else {
			throw SigningFileHandlerError.appNotFound
		}
		return app
	}

	private func _sign(_ app: AppInfoPresentable, options: Options, certificate: CertificatePair) async throws {
		try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
			FR.signPackageFile(app, using: options, icon: nil, certificate: certificate) { error in
				if let error {
					continuation.resume(throwing: error)
				} else {
					continuation.resume()
				}
			}
		}
	}

	private func _latestSigned(identifier: String, since date: Date) -> Signed? {
		let request: NSFetchRequest<Signed> = Signed.fetchRequest()
		request.predicate = NSPredicate(format: "identifier == %@ AND date >= %@", identifier, date as NSDate)
		request.sortDescriptors = [NSSortDescriptor(keyPath: \Signed.date, ascending: false)]
		return try? Storage.shared.context.fetch(request).first
	}

	private func _install(_ app: Signed) async throws {
		let viewModel = InstallerStatusViewModel(isIdevice: true)
		let archive = ArchiveHandler(app: app, viewModel: viewModel)
		try await archive.move()
		let package = try await archive.archive()

		try await Task.detached { try DevicePairing.prepareInstall() }.value
		let proxy = InstallationProxy(viewModel: viewModel)
		// Feather goes to the background, then iOS replaces it with the new copy.
		try await proxy.install(at: package, suspend: true)
	}

	// MARK: Clean-up

	private func _delete(_ app: AppInfoPresentable) {
		let uuid = app.uuid
		Storage.shared.deleteApp(for: app)
		var leftovers = UserDefaults.standard.stringArray(forKey: Keys.leftovers) ?? []
		leftovers.removeAll { $0 == uuid }
		UserDefaults.standard.set(leftovers, forKey: Keys.leftovers)
	}

	private func _rememberLeftover(_ uuid: String?) {
		guard let uuid else { return }
		var leftovers = UserDefaults.standard.stringArray(forKey: Keys.leftovers) ?? []
		leftovers.append(uuid)
		UserDefaults.standard.set(leftovers, forKey: Keys.leftovers)
	}

	private func _removeLeftovers() {
		let leftovers = UserDefaults.standard.stringArray(forKey: Keys.leftovers) ?? []
		guard !leftovers.isEmpty else { return }
		let context = Storage.shared.context
		for uuid in leftovers {
			let imported: NSFetchRequest<Imported> = Imported.fetchRequest()
			imported.predicate = NSPredicate(format: "uuid == %@", uuid)
			let signed: NSFetchRequest<Signed> = Signed.fetchRequest()
			signed.predicate = NSPredicate(format: "uuid == %@", uuid)
			let apps: [AppInfoPresentable] = ((try? context.fetch(imported)) ?? []) + ((try? context.fetch(signed)) ?? [])
			apps.forEach { Storage.shared.deleteApp(for: $0) }
			try? FileManager.default.removeItem(at: FileManager.default.unsigned(uuid))
			try? FileManager.default.removeItem(at: FileManager.default.signed(uuid))
		}
		UserDefaults.standard.removeObject(forKey: Keys.leftovers)
	}

	// MARK: Reminder

	/// Asks for notification permission the first time, then schedules the reminder.
	func setUpReminder() {
		UNUserNotificationCenter.current().getNotificationSettings { settings in
			Task { @MainActor in
				if settings.authorizationStatus == .notDetermined {
					let granted = (try? await UNUserNotificationCenter.current()
						.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
					self.remindersAllowed = granted
				} else {
					self.remindersAllowed = [.authorized, .provisional, .ephemeral].contains(settings.authorizationStatus)
				}
				self.scheduleReminder()
			}
		}
	}

	/// One notification, a day before Feather expires.
	func scheduleReminder() {
		let center = UNUserNotificationCenter.current()
		center.removePendingNotificationRequests(withIdentifiers: [Self.reminderIdentifier])
		guard let expiration, expiration > Date() else { return }

		var fireDate = expiration.addingTimeInterval(-24 * 60 * 60)
		if fireDate < Date().addingTimeInterval(60) {
			// Already inside the last day: remind once, not at every launch.
			let notified = UserDefaults.standard.object(forKey: Keys.notifiedExpiration) as? Date
			guard notified != expiration else { return }
			UserDefaults.standard.set(expiration, forKey: Keys.notifiedExpiration)
			fireDate = Date().addingTimeInterval(60)
		}

		let content = UNMutableNotificationContent()
		content.title = .localized("Feather expires soon")
		content.body = .localized("Open Feather and renew it before it expires, otherwise you will need Xcode to install it again.")
		content.sound = .default
		content.userInfo = ["url": Self.openURL.absoluteString]

		let components = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: fireDate)
		let request = UNNotificationRequest(
			identifier: Self.reminderIdentifier,
			content: content,
			trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
		)
		center.add(request) { error in
			if let error {
				Logger.misc.error("Renewal reminder not scheduled: \(error.localizedDescription)")
			} else {
				Logger.misc.info("Renewal reminder scheduled for \(fireDate) (Feather expires \(expiration))")
			}
		}
	}
}
#endif
