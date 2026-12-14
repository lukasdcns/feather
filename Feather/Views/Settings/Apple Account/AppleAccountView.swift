//
//  AppleAccountView.swift
//  Feather
//
//  Sign in with an Apple ID (and 2FA) so Feather creates certificates by itself.
//

#if !targetEnvironment(macCatalyst)
import SwiftUI
import NimbleViews
import PlumeKit

// MARK: - View
struct AppleAccountView: View {
	@StateObject private var _account = AppleAccountManager.shared
	@StateObject private var _renewal = SelfRenewal.shared

	@State private var _email = ""
	@State private var _password = ""
	@State private var _isSigningIn = false
	@State private var _errorMessage: String?

	// MARK: Body
	var body: some View {
		Form {
			_featherSection()
			if _account.isSignedIn {
				_signedIn()
			} else {
				_signInForm()
			}
		}
		.navigationTitle(.localized("Apple ID"))
		.onAppear {
			_renewal.reload()
			if _account.isSignedIn {
				_renewal.setUpReminder()
			}
		}
		.onChange(of: _account.isSignedIn) { signedIn in
			if signedIn {
				_renewal.setUpReminder()
			}
		}
		.alert(
			.localized("Renew Feather"),
			isPresented: Binding(get: { _renewal.errorMessage != nil }, set: { if !$0 { _renewal.errorMessage = nil } })
		) {
			Button(.localized("OK"), role: .cancel) { }
		} message: {
			Text(_renewal.errorMessage ?? "")
		}
		.sheet(isPresented: Binding(
			get: { _account.pendingTwoFactor != nil },
			// The sheet cannot be swiped away: it closes only through answerTwoFactor.
			set: { _ in }
		)) {
			if let request = _account.pendingTwoFactor {
				AppleAccountTwoFactorView(request: request)
			}
		}
		.alert(
			.localized("Error"),
			isPresented: Binding(get: { _errorMessage != nil }, set: { if !$0 { _errorMessage = nil } })
		) {
			Button(.localized("OK"), role: .cancel) { }
		} message: {
			Text(_errorMessage ?? "")
		}
	}
}

// MARK: - Extension: View
extension AppleAccountView {
	@ViewBuilder
	private func _featherSection() -> some View {
		NBSection("Feather") {
			LabeledContent(
				.localized("Expires"),
				value: _renewal.expiration?.formatted(date: .abbreviated, time: .shortened) ?? .localized("Unknown")
			)
			if let expiration = _renewal.expiration {
				LabeledContent(.localized("Time Left"), value: Self._timeLeft(until: expiration))
			}
			Button {
				_renewal.renew()
			} label: {
				HStack {
					Text(_renewalTitle)
					if _renewal.isRenewing {
						Spacer()
						ProgressView()
					}
				}
			}
			.disabled(_renewal.expiration == nil || _renewal.isRenewing)
		} footer: {
			VStack(alignment: .leading, spacing: 6) {
				Text(.localized("Feather signs a new copy of itself with your Apple ID and installs it over this one. Keep LocalDevVPN on. Your apps, certificates and sign-in stay. Renew before it expires: an expired Feather can only be installed again with Xcode."))
				if _renewal.remindersAllowed == false {
					Text(.localized("Reminder off: allow notifications for Feather in the Settings app to be reminded a day before it expires."))
				}
			}
		}
	}

	private var _renewalTitle: String {
		switch _renewal.step {
		case .idle: .localized("Renew Feather")
		case .certificate: .localized("Getting a certificate…")
		case .signing: .localized("Signing…")
		case .installing: .localized("Installing…")
		}
	}

	private static func _timeLeft(until date: Date) -> String {
		let interval = date.timeIntervalSinceNow
		guard interval > 0 else { return .localized("Expired") }
		let formatter = DateComponentsFormatter()
		formatter.allowedUnits = interval >= 24 * 60 * 60 ? [.day, .hour] : [.hour, .minute]
		formatter.unitsStyle = .full
		return formatter.string(from: interval) ?? ""
	}

	@ViewBuilder
	private func _signInForm() -> some View {
		NBSection(.localized("Apple ID")) {
			TextField(.localized("Email"), text: $_email)
				.textContentType(.username)
				.keyboardType(.emailAddress)
				.textInputAutocapitalization(.never)
				.autocorrectionDisabled()
			SecureField(.localized("Password"), text: $_password)
				.textContentType(.password)
		} footer: {
			Text(.localized("A free Apple ID works. Feather creates a certificate for each app you sign, valid 7 days. Your password is sent only to Apple and is never stored."))
		}

		Section {
			Button {
				_signIn()
			} label: {
				HStack {
					Text(.localized("Sign In"))
					if _isSigningIn {
						Spacer()
						ProgressView()
					}
				}
			}
			.disabled(_email.isEmpty || _password.isEmpty || _isSigningIn)
		}
	}

	@ViewBuilder
	private func _signedIn() -> some View {
		NBSection(.localized("Account")) {
			LabeledContent(.localized("Apple ID"), value: _account.email ?? "")
			if _account.teams.count > 1 {
				Picker(.localized("Team"), selection: Binding(
					get: { _account.teamID ?? "" },
					set: { id in
						if let team = _account.teams.first(where: { $0.teamId == id }) {
							_account.selectTeam(team)
						}
					}
				)) {
					ForEach(_account.teams) { team in
						Text(team.name).tag(team.teamId)
					}
				}
			} else {
				LabeledContent(.localized("Team"), value: _account.teamName ?? "")
			}
		}

		NBSection(.localized("Certificates")) {
			NavigationLink(.localized("Account Certificates")) {
				AppleAccountCertificatesView()
			}
			Toggle(.localized("Allow Certificate Reset"), isOn: $_account.allowCertificateReset)
		} footer: {
			Text(.localized("Feather only revokes its own old certificates, never Xcode's or another tool's. Apps signed with a revoked certificate stop opening."))
		}

		Section {
			Button(.localized("Sign Out"), role: .destructive) {
				_account.signOut()
			}
		}
	}

	private func _signIn() {
		_isSigningIn = true
		let email = _email.trimmingCharacters(in: .whitespaces)
		let password = _password
		Task {
			do {
				try await _account.signIn(email: email, password: password)
				_password = ""
			} catch {
				_errorMessage = error.localizedDescription
			}
			_isSigningIn = false
		}
	}
}

// MARK: - Two-factor
struct AppleAccountTwoFactorView: View {
	let request: PlumeTwoFactorRequest
	@State private var _code = ""

	var body: some View {
		NBNavigationView(.localized("Verification Code"), displayMode: .inline) {
			Form {
				Section {
					TextField(.localized("Code"), text: $_code)
						.keyboardType(.numberPad)
						.textContentType(.oneTimeCode)
				} footer: {
					Text(request.method == .sms
						? .localized("Enter the code sent by SMS.")
						: .localized("Enter the code shown on your other Apple devices."))
				}

				if !request.phones.isEmpty {
					NBSection(.localized("Send by SMS")) {
						ForEach(request.phones) { phone in
							Button(phone.number) {
								AppleAccountManager.shared.answerTwoFactor(.sendSMS(phoneID: phone.id))
							}
						}
					}
				}
			}
			.toolbar {
				NBToolbarButton(
					.localized("Cancel"),
					style: .text,
					placement: .cancellationAction
				) {
					AppleAccountManager.shared.answerTwoFactor(.cancel)
				}
				NBToolbarButton(
					.localized("Verify"),
					style: .text,
					placement: .confirmationAction,
					isDisabled: _code.count < 6
				) {
					AppleAccountManager.shared.answerTwoFactor(.code(_code))
				}
			}
		}
		.interactiveDismissDisabled()
	}
}
// MARK: - Account certificates
/// Every development certificate of the account, whatever tool created it, so the user
/// can free one when the account reaches its limit.
struct AppleAccountCertificatesView: View {
	@State private var _certificates: [PlumeCertificateInfo] = []
	@State private var _isLoading = false
	@State private var _toRevoke: PlumeCertificateInfo?
	@State private var _errorMessage: String?

	var body: some View {
		Form {
			Section {
				ForEach(_certificates) { cert in
					VStack(alignment: .leading, spacing: 4) {
						Text(AppleAccountManager.owner(of: cert))
							.font(.headline)
						Text(cert.name)
							.font(.footnote)
							.foregroundStyle(.secondary)
						Text(.localized("Expires") + " " + cert.expirationDate.formatted(date: .abbreviated, time: .omitted))
							.font(.footnote)
							.foregroundStyle(.secondary)
					}
					.swipeActions {
						Button(.localized("Revoke"), role: .destructive) {
							_toRevoke = cert
						}
					}
					.contextMenu {
						Button(.localized("Revoke"), systemImage: "xmark.seal", role: .destructive) {
							_toRevoke = cert
						}
					}
				}
			} footer: {
				Text(.localized("Swipe a certificate to revoke it. Apps signed with it stop opening. Keep the one named after your Mac: Xcode signed Feather with it."))
			}
		}
		.navigationTitle(.localized("Account Certificates"))
		.overlay {
			if _isLoading && _certificates.isEmpty {
				ProgressView()
			}
		}
		.refreshable { await _load() }
		.task { await _load() }
		.confirmationDialog(
			.localized("Revoke this certificate?"),
			isPresented: Binding(get: { _toRevoke != nil }, set: { if !$0 { _toRevoke = nil } }),
			titleVisibility: .visible,
			presenting: _toRevoke
		) { cert in
			Button(.localized("Revoke") + " " + AppleAccountManager.owner(of: cert), role: .destructive) {
				Task { await _revoke(cert) }
			}
		} message: { _ in
			Text(.localized("Apps signed with this certificate, by any tool, stop opening. This cannot be undone."))
		}
		.alert(
			.localized("Error"),
			isPresented: Binding(get: { _errorMessage != nil }, set: { if !$0 { _errorMessage = nil } })
		) {
			Button(.localized("OK"), role: .cancel) { }
		} message: {
			Text(_errorMessage ?? "")
		}
	}

	private func _load() async {
		_isLoading = true
		defer { _isLoading = false }
		do {
			_certificates = try await AppleAccountManager.shared.listCertificates()
		} catch {
			_errorMessage = error.localizedDescription
		}
	}

	private func _revoke(_ cert: PlumeCertificateInfo) async {
		do {
			try await AppleAccountManager.shared.revokeCertificate(cert)
			await _load()
		} catch {
			_errorMessage = error.localizedDescription
		}
	}
}
#endif
