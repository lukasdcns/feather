//
//  GitHubView.swift
//  Feather
//
//  Save, replace or delete the GitHub token used for private sources.
//  The saved token is never shown again.
//

import SwiftUI
import NimbleViews

// MARK: - View
struct GitHubView: View {
	@State private var _hasToken = GitHubAuth.hasToken
	@State private var _token = ""

	// MARK: Body
	var body: some View {
		Form {
			NBSection(.localized("Personal Access Token")) {
				Label(
					_hasToken ? .localized("Token saved") : .localized("No token"),
					systemImage: _hasToken ? "checkmark.circle" : "xmark.circle"
				)
				SecureField(.localized("Paste a token"), text: $_token)
					.textContentType(.password)
					.textInputAutocapitalization(.never)
					.autocorrectionDisabled()
				Button(.localized("Save")) {
					GitHubAuth.setToken(_token)
					_token = ""
					_hasToken = GitHubAuth.hasToken
				}
				.disabled(_token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
			} footer: {
				Text(.localized("Feather sends this token only to api.github.com and raw.githubusercontent.com, to read private sources and download their apps. Create a fine-grained token, read-only (Contents: read), limited to the repository."))
			}

			if _hasToken {
				Section {
					Button(.localized("Delete"), role: .destructive) {
						GitHubAuth.removeToken()
						_hasToken = GitHubAuth.hasToken
					}
				}
			}
		}
		.navigationTitle("GitHub")
	}
}
