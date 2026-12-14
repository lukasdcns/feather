//
//  RemotePairingPort.swift
//  Feather
//
//  Since iOS 26 the remote pairing service listens on a port chosen at boot (often,
//  not always, 49152) and advertises it over Bonjour as `_remotepairing._tcp`.
//  The port is read from the service's SRV record (DNSServiceResolve), without opening
//  a connection: on some devices a connection to the service never becomes ready.
//  Any host on the local network can advertise this service: a port is kept only when
//  it is announced on loopback (only the device itself can do that), or when the SRV
//  target resolves to the VPN peer address or to one of this device's own addresses.
//

import Foundation
import dnssd
import IDeviceSwift
import NimbleExtensions

enum RemotePairingPort {
	static let fallback: UInt16 = 49152

	/// What the last lookup found, shown when an install fails.
	private(set) static var lastDiagnostic = "bonjour: not run"

	/// Finds the port and gives it to IDeviceKit, which opens the install tunnel with it.
	/// Blocks up to `timeout`: call it off the main thread.
	static func apply(timeout: TimeInterval = 4) {
		guard HeartbeatManager.shared.isRsd else { return }
		let lookup = _Lookup(peerAddress: HeartbeatManager.shared.ipAddress)
		let port = lookup.run(timeout: timeout)
		lastDiagnostic = lookup.diagnostic
		HeartbeatManager.shared.port_rsd = port ?? fallback
	}
}

/// One browse + resolve + address pass. Every DNS-SD callback runs on `queue`.
private final class _Lookup {
	private let queue = DispatchQueue(label: "feather.remotepairing.port")
	private let found = DispatchSemaphore(value: 0)
	private let peerAddress: String
	private var browseRef: DNSServiceRef?
	private var resolveRefs: [DNSServiceRef] = []
	/// Address lookups of SRV targets, with the interface and port each one would vouch for.
	private var addressRefs: [DNSServiceRef: (interface: UInt32, port: UInt16)] = [:]
	private var services = 0
	private var browseError: DNSServiceErrorType = 0
	/// Every resolved port by interface index, verified or not (diagnostic only).
	private var seen: [UInt32: UInt16] = [:]
	/// Ports announced by this device, by interface index.
	private var verified: [UInt32: UInt16] = [:]
	private let loopback = if_nametoindex("lo0")

	/// IPv4 addresses of this device: its own announcements resolve to them, not to the VPN peer.
	private let ownAddresses: Set<String> = {
		var result = Set<String>()
		var list: UnsafeMutablePointer<ifaddrs>?
		guard getifaddrs(&list) == 0, let first = list else { return result }
		defer { freeifaddrs(list) }
		for entry in sequence(first: first, next: { $0.pointee.ifa_next }) {
			guard let address = entry.pointee.ifa_addr, address.pointee.sa_family == sa_family_t(AF_INET) else { continue }
			var text = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
			address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
				var addr = $0.pointee.sin_addr
				if inet_ntop(AF_INET, &addr, &text, socklen_t(INET_ADDRSTRLEN)) != nil {
					result.insert(String(cString: text))
				}
			}
		}
		return result
	}()

	init(peerAddress: String) {
		self.peerAddress = peerAddress
	}

	private var context: UnsafeMutableRawPointer { Unmanaged.passUnretained(self).toOpaque() }

	func run(timeout: TimeInterval) -> UInt16? {
		queue.sync {
			let error = DNSServiceBrowse(&browseRef, 0, 0, "_remotepairing._tcp", "local.", _browseReply, context)
			if error == kDNSServiceErr_NoError, let browseRef {
				DNSServiceSetDispatchQueue(browseRef, queue)
			} else {
				browseError = error
			}
		}

		_ = found.wait(timeout: .now() + timeout)

		return queue.sync {
			if let browseRef { DNSServiceRefDeallocate(browseRef) }
			resolveRefs.forEach { DNSServiceRefDeallocate($0) }
			addressRefs.keys.forEach { DNSServiceRefDeallocate($0) }
			browseRef = nil
			resolveRefs = []
			addressRefs = [:]
			// Only verified announcements count; the device's own one is on loopback.
			return verified[loopback] ?? verified.values.first
		}
	}

	var diagnostic: String {
		queue.sync {
			if browseError != 0 {
				return .localized("bonjour: browse error %lld (Local Network access denied?)", arguments: Int(browseError))
			}
			if verified.isEmpty {
				let list = seen.map { "if\($0.key)=\($0.value)" }.joined(separator: ", ")
				return .localized(
					"bonjour: no verified announcement (%lld seen, ports [%@]), fallback %lld",
					arguments: services, list, Int(RemotePairingPort.fallback)
				)
			}
			let list = verified.map { "if\($0.key)=\($0.value)" }.joined(separator: ", ")
			return .localized("bonjour: %lld verified announcement(s), ports [%@]", arguments: verified.count, list)
		}
	}

	fileprivate func didBrowse(interface: UInt32, name: UnsafePointer<CChar>, type: UnsafePointer<CChar>, domain: UnsafePointer<CChar>) {
		services += 1
		var ref: DNSServiceRef?
		guard
			DNSServiceResolve(&ref, 0, interface, name, type, domain, _resolveReply, context) == kDNSServiceErr_NoError,
			let ref
		else { return }
		DNSServiceSetDispatchQueue(ref, queue)
		resolveRefs.append(ref)
	}

	/// The SRV record gives a port and a target host: look the target up before trusting the port.
	fileprivate func didResolve(interface: UInt32, target: UnsafePointer<CChar>, port: UInt16) {
		seen[interface] = port
		// Only the device itself can announce on loopback.
		if interface == loopback {
			verified[interface] = port
			found.signal()
			return
		}
		var ref: DNSServiceRef?
		guard
			DNSServiceGetAddrInfo(&ref, 0, 0, DNSServiceProtocol(kDNSServiceProtocol_IPv4), target, _addressReply, context) == kDNSServiceErr_NoError,
			let ref
		else { return }
		addressRefs[ref] = (interface, port)
		DNSServiceSetDispatchQueue(ref, queue)
	}

	/// Called for each address of an SRV target; results keep coming during the timeout.
	fileprivate func didGetAddress(ref: DNSServiceRef, address: UnsafePointer<sockaddr>) {
		guard
			let announcement = addressRefs[ref],
			address.pointee.sa_family == sa_family_t(AF_INET)
		else { return }

		var text = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
		let resolved: String? = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
			var addr = $0.pointee.sin_addr
			return inet_ntop(AF_INET, &addr, &text, socklen_t(INET_ADDRSTRLEN)) != nil ? String(cString: text) : nil
		}
		guard let resolved, resolved == peerAddress || ownAddresses.contains(resolved) else { return }

		let wasEmpty = verified.isEmpty
		verified[announcement.interface] = announcement.port
		if announcement.interface == loopback || wasEmpty {
			found.signal()
		}
	}
}

private let _browseReply: DNSServiceBrowseReply = { _, flags, interface, error, name, type, domain, context in
	guard
		error == kDNSServiceErr_NoError,
		flags & DNSServiceFlags(kDNSServiceFlagsAdd) != 0,
		let name, let type, let domain, let context
	else { return }
	Unmanaged<_Lookup>.fromOpaque(context).takeUnretainedValue()
		.didBrowse(interface: interface, name: name, type: type, domain: domain)
}

private let _resolveReply: DNSServiceResolveReply = { _, _, interface, error, _, target, port, _, _, context in
	guard error == kDNSServiceErr_NoError, let target, let context else { return }
	// The port arrives in network byte order.
	Unmanaged<_Lookup>.fromOpaque(context).takeUnretainedValue()
		.didResolve(interface: interface, target: target, port: UInt16(bigEndian: port))
}

private let _addressReply: DNSServiceGetAddrInfoReply = { ref, flags, _, error, _, address, _, context in
	guard
		error == kDNSServiceErr_NoError,
		flags & DNSServiceFlags(kDNSServiceFlagsAdd) != 0,
		let ref, let address, let context
	else { return }
	Unmanaged<_Lookup>.fromOpaque(context).takeUnretainedValue()
		.didGetAddress(ref: ref, address: address)
}
