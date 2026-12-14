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
	@StateObject private var _model = GitHubSignInModel()

	// MARK: Body
	var body: some View {
		NBNavigationView(.localized("Sign in to GitHub"), displayMode: .inline) {
			Form {
				switch _model.state {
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
							_model.presentGitHub(code.verificationURI)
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
							_model.start()
						}
					}
				case .signedIn:
					EmptyView()
				}
			}
			.toolbar {
				NBToolbarButton(role: .cancel)
			}
			.onAppear {
				_model.startOnce()
			}
			.onChange(of: _model.isSignedIn) { isSignedIn in
				if isSignedIn { _dismiss() }
			}
		}
	}
}

// MARK: - Sign-in model
/// Runs the device flow in a task of its own, not tied to the view: github.com covers
/// the sheet, and SwiftUI cancels a view's `.task` when it is covered. The wait stops
/// only when the sheet is really closed (this model is released) or on Try Again.
@MainActor
final class GitHubSignInModel: ObservableObject {
	enum State {
		case requesting
		case waiting(GitHubOAuth.DeviceCode)
		case failed(String)
		case signedIn
	}

	@Published private(set) var state: State = .requesting

	var isSignedIn: Bool {
		if case .signedIn = state { return true }
		return false
	}

	private var _task: Task<Void, Never>?
	private var _hasStarted = false
	/// github.com, shown inside Feather so Feather stays in the foreground and keeps
	/// waiting: in Safari, iOS suspends it and drops the request in flight.
	/// Presented with UIKit: a SwiftUI sheet attached to a Form row closes on redraw.
	private weak var _gitHubController: SFSafariViewController?

	deinit {
		_task?.cancel()
	}

	func startOnce() {
		guard !_hasStarted else { return }
		_hasStarted = true
		start()
	}

	func start() {
		_task?.cancel()
		state = .requesting
		_task = Task { [weak self] in
			do {
				let code = try await GitHubOAuth.shared.startDeviceFlow()
				self?.state = .waiting(code)
				_ = try await GitHubOAuth.shared.poll(code)
				self?.closeGitHub()
				self?.state = .signedIn
			} catch is CancellationError {
				// The sheet was closed: stay signed out, no message.
			} catch let error as URLError where error.code == .cancelled {
				// Same, when the cancellation hit a request.
			} catch {
				self?.closeGitHub()
				self?.state = .failed(error.localizedDescription)
			}
		}
	}

	func presentGitHub(_ url: URL) {
		let controller = SFSafariViewController(url: url)
		UIApplication.topViewController()?.present(controller, animated: true)
		_gitHubController = controller
	}

	func closeGitHub() {
		_gitHubController?.dismiss(animated: true)
		_gitHubController = nil
	}
}
