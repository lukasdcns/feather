//
//  SignedAppCheck.swift
//  Feather
//
//  When iOS rejects a signed app ("A valid provisioning profile for this executable was
//  not found"), compares the app with its embedded profile to say what does not match.
//

import Foundation
import Security

enum SignedAppCheck {
	static func report(for app: AppInfoPresentable) -> String {
		guard let appURL = Storage.shared.getAppDirectory(for: app) else {
			return "check: app not found"
		}
		var lines: [String] = []

		let info = NSDictionary(contentsOf: appURL.appendingPathComponent("Info.plist"))
		let bundleID = info?["CFBundleIdentifier"] as? String ?? "?"
		lines.append("bundle: \(bundleID)")

		guard let profile = _profile(at: appURL.appendingPathComponent("embedded.mobileprovision")) else {
			lines.append("profile: missing or unreadable")
			return lines.joined(separator: "\n")
		}

		let entitlements = profile["Entitlements"] as? [String: Any] ?? [:]
		let appID = entitlements["application-identifier"] as? String ?? "?"
		let teamID = (profile["TeamIdentifier"] as? [String])?.first ?? "?"
		let appIDMatches = appID == "\(teamID).\(bundleID)" || appID == "\(teamID).*"
		lines.append("profile app id: \(appID) \(appIDMatches ? "✓" : "✗")")

		if let expiration = profile["ExpirationDate"] as? Date {
			lines.append("profile expires: \(expiration.formatted(date: .abbreviated, time: .shortened)) \(expiration > Date() ? "✓" : "✗")")
		}

		let devices = profile["ProvisionedDevices"] as? [String] ?? []
		if let udid = UserDefaults.standard.string(forKey: "feather.device.udid") {
			let listed = devices.contains { $0.caseInsensitiveCompare(udid) == .orderedSame }
			lines.append("device \(udid) in profile: \(listed ? "✓" : "✗") (\(devices.count) device(s))")
		} else {
			lines.append("profile devices: \(devices.joined(separator: ", "))")
		}

		let certs = (profile["DeveloperCertificates"] as? [Data] ?? [])
			.compactMap { SecCertificateCreateWithData(nil, $0 as CFData) }
			.compactMap { SecCertificateCopySubjectSummary($0) as String? }
		lines.append("profile certs: \(certs.joined(separator: "; "))")

		// Bundles that need their own profile on a free account.
		let nested = _nestedBundles(in: appURL)
		if !nested.isEmpty {
			lines.append("nested bundles ✗: \(nested.joined(separator: ", "))")
		}
		return lines.joined(separator: "\n")
	}

	/// The plist inside the CMS-signed profile.
	private static func _profile(at url: URL) -> [String: Any]? {
		guard
			let data = try? Data(contentsOf: url),
			let start = data.range(of: Data("<?xml".utf8)),
			let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex)
		else { return nil }
		let plist = data[start.lowerBound..<end.upperBound]
		return try? PropertyListSerialization.propertyList(from: plist, format: nil) as? [String: Any]
	}

	private static func _nestedBundles(in appURL: URL) -> [String] {
		guard let enumerator = FileManager.default.enumerator(
			at: appURL,
			includingPropertiesForKeys: nil
		) else { return [] }
		var result: [String] = []
		for case let url as URL in enumerator where ["app", "appex"].contains(url.pathExtension) {
			result.append(url.path.replacingOccurrences(of: appURL.path + "/", with: ""))
			enumerator.skipDescendants()
		}
		return result
	}
}
