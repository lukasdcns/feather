//
//  DevicePairing.swift
//  Feather
//
//  What the imported pairing file is, and the device UDID, whichever kind of
//  pairing file the user imported.
//

import CryptoKit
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
	/// Fingerprint of the pairing file the cached UDID was read with.
	private static let _udidPairingKey = "feather.device.udidPairingFile.lockdown"

	private static var _url: URL {
		URL(fileURLWithPath: HeartbeatManager.pairingFile())
	}

	private static func _plist() -> [String: Any]? {
		guard let data = try? Data(contentsOf: _url) else { return nil }
		return try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
	}

	/// SHA-256 of the imported pairing file.
	private static func _pairingFingerprint() -> String? {
		guard let data = try? Data(contentsOf: _url) else { return nil }
		return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
	}

	/// The UDID this pairing file belongs to: its own `UDID` field, or the UDID the
	/// tunnel gave for this same pairing file. `nil` when it is not known yet.
	private static var _expectedUDID: String? {
		if let udid = _plist()?["UDID"] as? String, !udid.isEmpty {
			return udid
		}
		guard
			let fingerprint = _pairingFingerprint(),
			UserDefaults.standard.string(forKey: _udidPairingKey) == fingerprint
		else { return nil }
		return UserDefaults.standard.string(forKey: _udidKey)
	}

	private static func _cache(udid: String) {
		UserDefaults.standard.set(udid, forKey: _udidKey)
		UserDefaults.standard.set(_pairingFingerprint(), forKey: _udidPairingKey)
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

	/// Readies the connection to the device before an IDevice install.
	static func prepareInstall() throws {
		if let problem {
			throw InstallProblem(message: problem)
		}
		// IDeviceKit leaves this flag set after a failed tunnel attempt, then
		// reports a missing RSD adapter forever: clear it before each install.
		if HeartbeatManager.shared.isRsd {
			HeartbeatManager.shared.isRestartInProgress = false
			RemotePairingPort.apply()
			// Refuse a tunnel that answers for another device than the pairing file's.
			if case .deviceMismatch? = _withTunnel({ _, _ in }) {
				throw InstallProblem(message: _TunnelFailure.deviceMismatch.message)
			}
		}
	}

	#if !targetEnvironment(macCatalyst)
	/// The device UDID: from a lockdown pairing file, from the device over the VPN tunnel
	/// for a remote pairing file, or the last one found.
	static func udid() throws -> String {
		if let udid = _plist()?["UDID"] as? String, !udid.isEmpty {
			_cache(udid: udid)
			return udid
		}
		var failure: _TunnelFailure?
		if kind == .remote {
			RemotePairingPort.apply()
			var udid: String?
			failure = _withTunnel { _, tunnelUDID in udid = tunnelUDID }
			if let udid {
				_cache(udid: udid)
				return udid
			}
			// Never fall back to the cached UDID when the tunnel is someone else's.
			if case .deviceMismatch? = failure {
				throw InstallProblem(message: _TunnelFailure.deviceMismatch.message)
			}
		}
		if let udid = _expectedUDID {
			return udid
		}
		if let failure {
			// Say why the tunnel could not give the UDID.
			let missing = AppleAccountError.missingUDID.errorDescription ?? ""
			throw InstallProblem(message: missing + "\n\n" + failure.message + "\n" + RemotePairingPort.lastDiagnostic)
		}
		throw AppleAccountError.missingUDID
	}
	#endif

	/// Tries the same tunnel as the installer and returns why it fails, or `nil` if it works.
	static func tunnelError() -> String? {
		_withTunnel { _, _ in }?.message
	}

	private enum _TunnelFailure: Error {
		case failed(String)
		/// The handshake answered with another UDID than the pairing file's.
		case deviceMismatch

		var message: String {
			switch self {
			case .failed(let message):
				return message
			case .deviceMismatch:
				return .localized("The device behind the tunnel does not match the pairing file. Check that LocalDevVPN is connected and that the pairing file belongs to this device.")
			}
		}
	}

	/// Opens an RSD tunnel to the device over LocalDevVPN, checks that the device is the
	/// pairing file's, runs `body` with the handshake and the device UDID, closes it.
	/// Returns why the tunnel cannot be used, or `nil` when `body` ran.
	private static func _withTunnel(_ body: (OpaquePointer, String) -> Void) -> _TunnelFailure? {
		var pairingFile: OpaquePointer?
		if let error = rp_pairing_file_read(_url.path, &pairingFile) {
			defer { idevice_error_free(error) }
			return .failed("rp_pairing_file_read: " + (error.pointee.message.map { String(cString: $0) } ?? "\(error.pointee.code)"))
		}
		guard let pairingFile else { return .failed("rp_pairing_file_read: no file") }
		defer { rp_pairing_file_free(pairingFile) }

		var addr = sockaddr_in()
		addr.sin_family = sa_family_t(AF_INET)
		addr.sin_port = CFSwapInt16HostToBig(HeartbeatManager.shared.port_rsd)
		guard inet_pton(AF_INET, HeartbeatManager.shared.ipAddress, &addr.sin_addr) == 1 else {
			return .failed("invalid address")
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
			return .failed("tunnel (\(HeartbeatManager.shared.ipAddress):\(HeartbeatManager.shared.port_rsd)): \(message) [\(error.pointee.code)]")
		}
		guard let adapter, let handshake else { return .failed("tunnel: no handshake") }

		// The RSD handshake UUID is not the UDID Apple expects: ask lockdown for it.
		let udid: String
		switch _uniqueDeviceID(adapter: adapter, handshake: handshake) {
		case .success(let value): udid = value
		case .failure(let failure): return failure
		}

		if let expected = _expectedUDID, expected.caseInsensitiveCompare(udid) != .orderedSame {
			return .deviceMismatch
		}
		body(handshake, udid)
		return nil
	}

	/// Reads `UniqueDeviceID` from lockdown through the tunnel.
	private static func _uniqueDeviceID(adapter: OpaquePointer, handshake: OpaquePointer) -> Result<String, _TunnelFailure> {
		func message(_ error: UnsafeMutablePointer<IdeviceFfiError>) -> String {
			error.pointee.message.map { String(cString: $0) } ?? "\(error.pointee.code)"
		}
		var client: OpaquePointer?
		if let error = lockdownd_connect_rsd(adapter, handshake, &client) {
			defer { idevice_error_free(error) }
			return .failure(.failed("lockdownd_connect_rsd: " + message(error)))
		}
		guard let client else { return .failure(.failed("lockdownd_connect_rsd: no client")) }
		defer { lockdownd_client_free(client) }

		var value: plist_t?
		if let error = lockdownd_get_value(client, "UniqueDeviceID", nil, &value) {
			defer { idevice_error_free(error) }
			return .failure(.failed("UniqueDeviceID: " + message(error)))
		}
		guard let value else { return .failure(.failed("UniqueDeviceID: no value")) }
		defer { plist_free(value) }

		var string: UnsafeMutablePointer<CChar>?
		plist_get_string_val(value, &string)
		guard let string else { return .failure(.failed("UniqueDeviceID: not a string")) }
		defer { plist_mem_free(string) }
		let udid = String(cString: string)
		return udid.isEmpty ? .failure(.failed("UniqueDeviceID: empty")) : .success(udid)
	}
}
