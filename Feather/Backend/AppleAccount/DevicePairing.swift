//
//  DevicePairing.swift
//  Feather
//
//  What the imported pairing file is, and the device UDID, whichever kind of
//  pairing file the user imported.
//

import Foundation
import IDevice
import IDeviceSwift
import NimbleExtensions

enum DevicePairing {
	enum Kind {
		/// Lockdown pairing record: works up to iOS 17.3 (heartbeat over the VPN).
		case lockdown
		/// Remote pairing record: required from iOS 17.4 (RSD tunnel over the VPN).
		case remote
	}

	private static let _udidKey = "feather.device.udid"

	private static var _url: URL {
		URL(fileURLWithPath: HeartbeatManager.pairingFile())
	}

	private static func _plist() -> [String: Any]? {
		guard let data = try? Data(contentsOf: _url) else { return nil }
		return try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
	}

	/// `nil` when no pairing file was imported.
	static var kind: Kind? {
		guard FileManager.default.fileExists(atPath: _url.path) else { return nil }
		return _plist()?["DeviceCertificate"] != nil ? .lockdown : .remote
	}

	/// The kind this iOS version needs.
	static var requiredKind: Kind {
		HeartbeatManager.shared.isRsd ? .remote : .lockdown
	}

	/// Explains what is wrong with the pairing file, or `nil` when it fits this iOS version.
	static var problem: String? {
		switch kind {
		case nil:
			return .localized("No pairing file. Import one in Settings, Installation.")
		case .lockdown? where requiredKind == .remote:
			return .localized("This pairing file is the old kind. From iOS 17.4, generate a remote pairing file in Impactor (Utilities, remote pairing on), then import it in Settings, Installation.")
		default:
			return nil
		}
	}

	#if !targetEnvironment(macCatalyst)
	/// The device UDID: from a lockdown pairing file, from the device over the VPN tunnel
	/// for a remote pairing file, or the last one found.
	static func udid() throws -> String {
		if let udid = _plist()?["UDID"] as? String, !udid.isEmpty {
			UserDefaults.standard.set(udid, forKey: _udidKey)
			return udid
		}
		if kind == .remote {
			RemotePairingPort.apply()
		}
		if kind == .remote, let udid = _udidFromTunnel() {
			UserDefaults.standard.set(udid, forKey: _udidKey)
			return udid
		}
		if let udid = UserDefaults.standard.string(forKey: _udidKey) {
			return udid
		}
		throw AppleAccountError.missingUDID
	}

	/// Opens a short-lived RSD tunnel through LocalDevVPN and asks the device its UDID.
	private static func _udidFromTunnel() -> String? {
		var udid: String?
		_ = _withTunnel { handshake in
			var uuid: UnsafeMutablePointer<CChar>?
			guard rsd_get_uuid(handshake, &uuid) == nil, let uuid else { return }
			udid = String(cString: uuid)
			rsd_free_string(uuid)
		}
		return udid
	}
	#endif

	/// Tries the same tunnel as the installer and returns why it fails, or `nil` if it works.
	static func tunnelError() -> String? {
		_withTunnel { _ in }
	}

	/// Opens an RSD tunnel to the device over LocalDevVPN, runs `body`, closes it.
	/// Returns the error message when the tunnel cannot be opened.
	private static func _withTunnel(_ body: (OpaquePointer) -> Void) -> String? {
		var pairingFile: OpaquePointer?
		if let error = rp_pairing_file_read(_url.path, &pairingFile) {
			defer { idevice_error_free(error) }
			return "rp_pairing_file_read: " + (error.pointee.message.map { String(cString: $0) } ?? "\(error.pointee.code)")
		}
		guard let pairingFile else { return "rp_pairing_file_read: no file" }
		defer { rp_pairing_file_free(pairingFile) }

		var addr = sockaddr_in()
		addr.sin_family = sa_family_t(AF_INET)
		addr.sin_port = CFSwapInt16HostToBig(HeartbeatManager.shared.port_rsd)
		guard inet_pton(AF_INET, HeartbeatManager.shared.ipAddress, &addr.sin_addr) == 1 else {
			return "invalid address"
		}

		var adapter: OpaquePointer?
		var handshake: OpaquePointer?
		let error = withUnsafePointer(to: &addr) {
			$0.withMemoryRebound(to: idevice_sockaddr.self, capacity: 1) { ptr in
				tunnel_create_rppairing(
					ptr,
					socklen_t(MemoryLayout<sockaddr_in>.size),
					"Feather",
					pairingFile,
					nil,
					nil,
					&adapter,
					&handshake
				)
			}
		}
		defer {
			if let handshake { rsd_handshake_free(handshake) }
			if let adapter { adapter_free(adapter) }
		}
		if let error {
			defer { idevice_error_free(error) }
			let message = error.pointee.message.map { String(cString: $0) } ?? ""
			return "tunnel (\(HeartbeatManager.shared.ipAddress):\(HeartbeatManager.shared.port_rsd)): \(message) [\(error.pointee.code)]"
		}
		guard let handshake else { return "tunnel: no handshake" }
		body(handshake)
		return nil
	}
}
