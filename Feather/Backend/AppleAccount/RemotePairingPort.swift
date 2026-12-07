//
//  RemotePairingPort.swift
//  Feather
//
//  Since iOS 26 the remote pairing service listens on a port chosen at boot (often,
//  not always, 49152) and advertises it over Bonjour as `_remotepairing._tcp`.
//  The port is read from the service's SRV record (DNSServiceResolve), without opening
//  a connection: on some devices a connection to the service never becomes ready.
//

import Foundation
import dnssd
import IDeviceSwift

enum RemotePairingPort {
	static let fallback: UInt16 = 49152

	/// What the last lookup found, shown when an install fails.
	private(set) static var lastDiagnostic = "bonjour: not run"

	/// Finds the port and gives it to IDeviceKit, which opens the install tunnel with it.
	/// Blocks up to `timeout`: call it off the main thread.
	static func apply(timeout: TimeInterval = 4) {
		guard HeartbeatManager.shared.isRsd else { return }
		let lookup = _Lookup()
		let port = lookup.run(timeout: timeout)
		lastDiagnostic = lookup.diagnostic
		HeartbeatManager.shared.port_rsd = port ?? fallback
	}
}

/// One browse + resolve pass. Every DNS-SD callback runs on `queue`.
private final class _Lookup {
	private let queue = DispatchQueue(label: "feather.remotepairing.port")
	private let found = DispatchSemaphore(value: 0)
	private var browseRef: DNSServiceRef?
	private var resolveRefs: [DNSServiceRef] = []
	private var services = 0
	private var browseError: DNSServiceErrorType = 0
	/// Resolved ports by interface index.
	private var ports: [UInt32: UInt16] = [:]
	private let loopback = if_nametoindex("lo0")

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
			browseRef = nil
			resolveRefs = []
			// The device's own service is the one on the loopback interface.
			return ports[loopback] ?? ports.values.first
		}
	}

	var diagnostic: String {
		queue.sync {
			if browseError != 0 {
				return "bonjour: browse error \(browseError) (Local Network access denied?)"
			}
			let list = ports.map { "if\($0.key)=\($0.value)" }.joined(separator: ", ")
			return "bonjour: \(services) service(s), ports [\(list)]"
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

	fileprivate func didResolve(interface: UInt32, port: UInt16) {
		let wasEmpty = ports.isEmpty
		ports[interface] = port
		if interface == loopback || wasEmpty {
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

private let _resolveReply: DNSServiceResolveReply = { _, _, interface, error, _, _, port, _, _, context in
	guard error == kDNSServiceErr_NoError, let context else { return }
	// The port arrives in network byte order.
	Unmanaged<_Lookup>.fromOpaque(context).takeUnretainedValue()
		.didResolve(interface: interface, port: UInt16(bigEndian: port))
}
