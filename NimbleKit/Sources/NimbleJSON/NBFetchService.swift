//
//  FetchService.swift
//  Loader
//
//  Created by samara on 14.03.2025.
//

import Foundation

// MARK: - Class
public class NBFetchService {
	
	public enum NBFetchServiceError: Error, LocalizedError {
		case invalidURL
		case networkError(Error)
		case noData
		case parsingError(Error)
		
		public var errorDescription: String? {
			switch self {
			case .invalidURL: "The URL is invalid."
			case .networkError(let error): "Network error: \(error.localizedDescription)"
			case .noData: "No data received."
			case .parsingError(let error): "Failed to parse data: \(error.localizedDescription)"
			}
		}
	}
	
	/// Applied to every request before it is sent (for example to add an `Authorization` header).
	/// Set once at launch, before any fetch.
	nonisolated(unsafe) public static var requestModifier: (@Sendable (URLRequest) -> URLRequest)?
	
	/// Applied to the new request of every redirect (for example to drop an `Authorization`
	/// header the new host must not receive). `nil` follows redirects unchanged.
	/// Set once at launch, before any fetch.
	nonisolated(unsafe) public static var redirectModifier: (@Sendable (URLRequest) -> URLRequest)?
	
	private static let _session = URLSession(
		configuration: .default,
		delegate: _RedirectDelegate(),
		delegateQueue: nil
	)
	
	public init() {}
}

// MARK: - Redirects
private final class _RedirectDelegate: NSObject, URLSessionTaskDelegate {
	func urlSession(
		_ session: URLSession,
		task: URLSessionTask,
		willPerformHTTPRedirection response: HTTPURLResponse,
		newRequest request: URLRequest,
		completionHandler: @escaping (URLRequest?) -> Void
	) {
		completionHandler(NBFetchService.redirectModifier?(request) ?? request)
	}
}

// MARK: - Class extension: fetch
extension NBFetchService {
	public func fetch<T: Decodable>(
		from urlString: String,
		completion: @escaping (Result<T, Error>) -> Void
	) {
		guard let url = URL(string: urlString) else {
			completion(.failure(NBFetchServiceError.invalidURL))
			return
		}
		
		fetch(from: url, completion: completion)
	}
	
	public func fetch<T: Decodable>(
		from url: URL,
		completion: @escaping (Result<T, Error>) -> Void
	) {
		DispatchQueue.global(qos: .userInitiated).async {
			var request = URLRequest(url: url)
			if let modifier = NBFetchService.requestModifier {
				request = modifier(request)
			}
			
			let task = NBFetchService._session.dataTask(with: request) { data, response, error in
				if let error = error {
					completion(.failure(NBFetchServiceError.networkError(error)))
					return
				}
				
				guard let data = data else {
					completion(.failure(NBFetchServiceError.noData))
					return
				}
				
				do {
					let decoder = JSONDecoder()
					let decodedData = try decoder.decode(T.self, from: data)
					completion(.success(decodedData))
				} catch {
					completion(.failure(NBFetchServiceError.parsingError(error)))
				}
			}
			
			task.resume()
		}
	}
}
