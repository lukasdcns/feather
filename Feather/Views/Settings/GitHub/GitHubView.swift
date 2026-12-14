//
//  GitHubView.swift
//  Feather
//
//  The GitHub account used for private sources: sign in with a code entered
//  on github.com, see the account, sign out. No token is ever shown.
//

import SafariServices
import SwiftUI
import NimbleViews

// MARK: - View
struct GitHubView: View {
	@State private var _login = GitHubSession.load()?.login
	@State private var _needsReconnect = GitHubOAuth.needsReconnect
	@State private var _isSigningIn = false

	private let _authorizationsURL = URL(string: "https://github.com/settings/apps/authorizations")!

	// MARK: Body
	var body: some View {
		Form {
			NBSection(.localized("GitHub Account")) {
				if let login = _login {
					Label(String.localized("Signed in as %@", arguments: login), systemImage: "checkmark.circle")
					Link(.localized("Manage access on github.com"), destination: _authorizationsURL)
					Button(.localized("Sign Out"), role: .destructive) {
						Task { await GitHubOAuth.shared.signOut() }
					}
				} else {
					if _needsReconnect {
						Label(.localized("Your GitHub session has ended. Sign in again."), systemImage: "exclamationmark.triangle")
					}
					Button(.localized("Sign in to GitHub")) {
						_isSigningIn = true
					}
				}
			} footer: {
				Text(.localized("Feather sends the GitHub access only to api.github.com and raw.githubusercontent.com, to read private sources and download their apps. Signing out erases it from this device; to revoke it, open github.com > Settings > Applications."))
			}
		}
		.navigationTitle("GitHub")
		.sheet(isPresented: $_isSigningIn) {
			GitHubSignInView()
		}
		.onReceive(NotificationCenter.default.publisher(for: .gitHubSessionDidChange)) { _ in
			_reload()
		}
		.onAppear(perform: _reload)
	}

	private func _reload() {
		_login = GitHubSession.load()?.login
		_needsReconnect = GitHubOAuth.needsReconnect
	}
}

// MARK: - Sign in
/// Shows the code to enter on github.com and waits for the authorization.
/// Closing the sheet cancels the wait.
struct GitHubSignInView: View {
	@Environment(\.dismiss) private var _dismiss

	private enum _State {
		case requesting
		case waiting(GitHubOAuth.DeviceCode)
		case failed(String)
	}

	@State private var _state: _State = .requesting
	@State private var _attempt = 0
	/// github.com, shown inside Feather so Feather stays in the foreground and keeps
	/// waiting: in Safari, iOS suspends it and drops the request in flight.
	/// Presented with UIKit: a SwiftUI sheet attached to a Form row closes on redraw.
	@State private var _gitHubController: SFSafariViewController?

	// MARK: Body
	var body: some View {
		NBNavigationView(.localized("Sign in to GitHub"), displayMode: .inline) {
			Form {
				switch _state {
				case .requesting:
					Section {
						ProgressView()
							.frame(maxWidth: .infinity)
					}
				case .waiting(let code):
					NBSection(.localized("Enter this code on GitHub")) {
						Text(verbatim: code.userCode)
							.font(.system(.largeTitle, design: .monospaced).weight(.semibold))
							.textSelection(.enabled)
							.frame(maxWidth: .infinity)
							.padding(.vertical, 8)
						Button(.localized("Copy and Open GitHub"), systemImage: "arrow.up.forward.app") {
							UIPasteboard.general.string = code.userCode
							_presentGitHub(code.verificationURI)
						}
					}
					Section {
						HStack(spacing: 8) {
							ProgressView()
							Text(.localized("Waiting for authorization…"))
								.foregroundStyle(.secondary)
						}
					}
				case .failed(let message):
					Section {
						Label(message, systemImage: "xmark.circle")
						Button(.localized("Try Again")) {
							_attempt += 1
						}
					}
				}
			}
			.toolbar {
				NBToolbarButton(role: .cancel)
			}
			.task(id: _attempt) {
				await _signIn()
			}
		}
	}

	private func _presentGitHub(_ url: URL) {
		let controller = SFSafariViewController(url: url)
		UIApplication.topViewController()?.present(controller, animated: true)
		_gitHubController = controller
	}

	private func _closeGitHub() {
		_gitHubController?.dismiss(animated: true)
		_gitHubController = nil
	}

	private func _signIn() async {
		_state = .requesting
		do {
			let code = try await GitHubOAuth.shared.startDeviceFlow()
			_state = .waiting(code)
			_ = try await GitHubOAuth.shared.poll(code)
			_closeGitHub()
			_dismiss()
		} catch is CancellationError {
			// Cancelled in Feather: stay signed out, no message.
		} catch let error as URLError where error.code == .cancelled {
			// Same, when the cancellation hit a request.
		} catch {
			_closeGitHub()
			_state = .failed(error.localizedDescription)
		}
	}
}
