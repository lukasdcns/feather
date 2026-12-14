//
//  FileManager+documents.swift
//  Feather
//
//  Created by samara on 11.04.2025.
//

import Foundation

extension FileManager {
	/// Gives apps Signed directory
	var archives: URL {
		URL.documentsDirectory.appendingPathComponent("Archives")
	}
	
	/// Gives apps Signed directory
	var signed: URL {
		URL.documentsDirectory.appendingPathComponent("Signed")
	}
	
	/// Gives apps Signed directory with a UUID appending path
	func signed(_ uuid: String) -> URL {
		signed.appendingPathComponent(uuid)
	}
	
	/// Gives apps Unsigned directory
	var unsigned: URL {
		URL.documentsDirectory.appendingPathComponent("Unsigned")
	}
	
	/// Gives apps Unsigned directory with a UUID appending path
	func unsigned(_ uuid: String) -> URL {
		unsigned.appendingPathComponent(uuid)
	}
	
	/// Gives apps Certificates directory
	var certificates: URL {
		URL.documentsDirectory.appendingPathComponent("Certificates")
	}
	/// Gives apps Certificates directory with a UUID appending path
	func certificates(_ uuid: String) -> URL {
		certificates.appendingPathComponent(uuid)
	}
	
	/// Certificates provisioned with the Apple ID: in Application Support, outside the
	/// `Documents` folder that file sharing exposes. Their p12 has no password.
	var secureCertificates: URL {
		URL.applicationSupportDirectory.appendingPathComponent("Certificates")
	}
	/// Gives the secure Certificates directory with a UUID appending path
	func secureCertificates(_ uuid: String) -> URL {
		secureCertificates.appendingPathComponent(uuid)
	}
	
	/// Creates the secure directory for `uuid`, readable only while the device is unlocked.
	func createSecureCertificateDirectory(_ uuid: String) throws -> URL {
		let directory = secureCertificates(uuid)
		try createDirectory(
			at: directory,
			withIntermediateDirectories: true,
			attributes: [.protectionKey: FileProtectionType.complete]
		)
		try protectCompletely(secureCertificates)
		return directory
	}
	
	/// Sets `FileProtectionType.complete` on `url` and, for a directory, on everything inside it.
	func protectCompletely(_ url: URL) throws {
		let attributes: [FileAttributeKey: Any] = [.protectionKey: FileProtectionType.complete]
		try setAttributes(attributes, ofItemAtPath: url.path)
		guard let enumerator = enumerator(at: url, includingPropertiesForKeys: nil) else { return }
		for case let item as URL in enumerator {
			try setAttributes(attributes, ofItemAtPath: item.path)
		}
	}
}
