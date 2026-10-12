import Foundation
import Network

struct DiscoveryEndpoint: Hashable, Sendable {
	private static let forbiddenHostCharacters = CharacterSet.whitespacesAndNewlines
		.union(.controlCharacters)
		.union(CharacterSet(charactersIn: "/?#@[]\\"))
	private static let allowedScopeCharacters = CharacterSet(
		charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-"
	)

	var host: String
	var port: UInt16

	init?(host: String, port: UInt16) {
		var host = host.trimmingCharacters(in: .whitespacesAndNewlines)
		if host.hasPrefix("["), host.hasSuffix("]") {
			host.removeFirst()
			host.removeLast()
		}
		while host.hasSuffix(".") {
			host.removeLast()
		}

		guard !host.isEmpty, host.utf8.count <= 255, port > 0 else { return nil }
		guard host.rangeOfCharacter(from: Self.forbiddenHostCharacters) == nil else { return nil }

		if host.contains(":") {
			let components = host.split(separator: "%", maxSplits: 1, omittingEmptySubsequences: false)
			guard let address = IPv6Address(String(components[0])) else { return nil }

			if components.count == 2 {
				let scope = String(components[1])
				guard !scope.isEmpty, scope.utf8.count <= 32 else { return nil }
				guard scope.rangeOfCharacter(from: Self.allowedScopeCharacters.inverted) == nil else { return nil }
				guard !scope.lowercased().hasPrefix("25") else { return nil }
				host = "\(address.debugDescription)%\(scope)"
			} else {
				host = address.debugDescription
			}
		} else if let address = IPv4Address(host) {
			// Network includes interface scopes in IPv4 descriptions; HTTP URLs cannot.
			host = IPv4Address(address.rawValue)!.debugDescription
		} else {
			let labels = host.split(separator: ".", omittingEmptySubsequences: false)
			guard !labels.isEmpty else { return nil }
			guard labels.allSatisfy({ label in
				!label.isEmpty && label.utf8.count <= 63 && label.unicodeScalars.allSatisfy {
					CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_"
				}
			}) else { return nil }
		}

		self.host = host.lowercased()
		self.port = port
	}

	init?(networkEndpoint: NWEndpoint, portOverride: UInt16? = nil) {
		guard case let .hostPort(host, port) = networkEndpoint else { return nil }

		let hostName: String
		switch host {
		case let .name(name, _):
			hostName = name
		case let .ipv4(address):
			hostName = address.debugDescription
		case let .ipv6(address):
			hostName = address.debugDescription
		@unknown default:
			return nil
		}

		self.init(host: hostName, port: portOverride ?? port.rawValue)
	}

	var baseURL: URL? {
		url(path: "")
	}

	var versionURL: URL? {
		url(path: "/version")
	}

	private func url(path: String) -> URL? {
		if host.contains(":") {
			let encodedHost = host.replacingOccurrences(of: "%", with: "%25")
			return URL(string: "http://[\(encodedHost)]:\(port)\(path)")
		}

		var components = URLComponents()
		components.scheme = "http"
		components.host = host
		components.port = Int(port)
		components.path = path
		return components.url
	}
}

struct ProPresenterVersionResponse: Decodable, Equatable, Sendable {
	var name: String
	var platform: String
	var osVersion: String
	var hostDescription: String
	var apiVersion: String

	private enum CodingKeys: String, CodingKey {
		case name
		case platform
		case osVersion = "os_version"
		case hostDescription = "host_description"
		case apiVersion = "api_version"
	}
}

struct ProPresenterHostValidator: DiscoveryCandidateValidating {
	static let maximumResponseBytes = 65_536

	private static let sharedSession: URLSession = {
		let configuration = URLSessionConfiguration.ephemeral
		configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
		configuration.urlCache = nil
		configuration.httpCookieStorage = nil
		configuration.httpShouldSetCookies = false
		configuration.urlCredentialStorage = nil
		configuration.waitsForConnectivity = false
		configuration.connectionProxyDictionary = [:]
		return URLSession(
			configuration: configuration,
			delegate: ProPresenterValidationSessionDelegate(),
			delegateQueue: nil
		)
	}()

	private let session: URLSession

	init() {
		self.session = Self.sharedSession
	}

	init(session: URLSession) {
		self.session = session
	}

	func validate(_ candidate: DiscoveryCandidate) async throws -> ProPresenterHost? {
		let endpoint: DiscoveryEndpoint?
		if case .service = candidate.endpoint {
			endpoint = try await resolve(candidate.endpoint)
		} else {
			endpoint = DiscoveryEndpoint(networkEndpoint: candidate.endpoint)
		}
		guard let endpoint else { return nil }
		return try await validate(endpoint, sources: [candidate.source], timeout: .seconds(2))
	}

	private func resolve(_ endpoint: NWEndpoint) async throws -> DiscoveryEndpoint? {
		let connection = NWConnection(to: endpoint, using: .tcp)
		let (states, continuation) = AsyncStream<NWConnection.State>.makeStream()
		connection.stateUpdateHandler = { continuation.yield($0) }
		connection.start(queue: DispatchQueue(label: "swift-propresenter.resolve"))
		defer {
			connection.cancel()
			continuation.finish()
		}
		for await state in states {
			try Task.checkCancellation()
			switch state {
			case .ready:
				return connection.currentPath?.remoteEndpoint.flatMap { DiscoveryEndpoint(networkEndpoint: $0) }
			case .failed, .waiting, .cancelled:
				return nil
			default:
				break
			}
		}
		throw CancellationError()
	}

	func validate(
		_ endpoint: DiscoveryEndpoint,
		sources: Set<ProPresenterHost.DiscoverySource>,
		timeout: Duration
	) async throws -> ProPresenterHost? {
		guard let versionURL = endpoint.versionURL else { return nil }
		try Task.checkCancellation()

		let effectiveTimeout = timeout < .milliseconds(100) ? Duration.milliseconds(100) : timeout

		var versionRequest = URLRequest(
			url: versionURL,
			cachePolicy: .reloadIgnoringLocalCacheData,
			timeoutInterval: effectiveTimeout.timeInterval
		)
		versionRequest.httpMethod = "GET"
		versionRequest.setValue("application/json", forHTTPHeaderField: "Accept")
		let request = versionRequest

		do {
			return try await withThrowingTaskGroup(of: ProPresenterHost?.self) { group in
				group.addTask {
					let (bytes, response) = try await session.bytes(for: request)
					guard let response = response as? HTTPURLResponse else { return nil }
					guard response.url == versionURL else { return nil }
					guard response.expectedContentLength <= Self.maximumResponseBytes else { return nil }

					var data = Data()
					data.reserveCapacity(max(0, Int(response.expectedContentLength)))
					for try await byte in bytes {
						guard data.count < Self.maximumResponseBytes else {
							throw ProPresenterHostValidationError.responseTooLarge
						}
						data.append(byte)
					}
					try Task.checkCancellation()

					return makeHost(
						from: data,
						statusCode: response.statusCode,
						endpoint: endpoint,
						sources: sources
					)
				}
				group.addTask {
					try await Task.sleep(for: effectiveTimeout)
					throw ProPresenterHostValidationError.timedOut
				}

				let result = try await group.next() ?? nil
				group.cancelAll()
				return result
			}
		} catch {
			try Task.checkCancellation()
			return nil
		}
	}

	func makeHost(
		from data: Data,
		statusCode: Int,
		endpoint: DiscoveryEndpoint,
		sources: Set<ProPresenterHost.DiscoverySource>
	) -> ProPresenterHost? {
		guard data.count <= Self.maximumResponseBytes else { return nil }
		guard (200 ..< 300).contains(statusCode), let baseURL = endpoint.baseURL else { return nil }
		guard let version = try? JSONDecoder().decode(ProPresenterVersionResponse.self, from: data) else { return nil }
		guard isSafeMetadata(version.name), isSafeMetadata(version.apiVersion) else { return nil }
		guard isSafeMetadata(version.platform), isSafeMetadata(version.osVersion) else { return nil }
		guard isSafeMetadata(version.hostDescription) else { return nil }
		guard version.hostDescription.lowercased().hasPrefix("propresenter") else { return nil }

		return ProPresenterHost(
			name: version.name,
			baseURL: baseURL,
			platform: version.platform,
			osVersion: version.osVersion,
			hostDescription: version.hostDescription,
			apiVersion: version.apiVersion,
			discoverySources: sources
		)
	}

	private func isSafeMetadata(_ value: String) -> Bool {
		!value.isEmpty && value.utf8.count <= 1_024 && value.rangeOfCharacter(from: .controlCharacters) == nil
	}
}

final class ProPresenterValidationSessionDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
	func urlSession(
		_: URLSession,
		task _: URLSessionTask,
		willPerformHTTPRedirection _: HTTPURLResponse,
		newRequest _: URLRequest,
		completionHandler: @escaping @Sendable (URLRequest?) -> Void
	) {
		completionHandler(nil)
	}
}

private enum ProPresenterHostValidationError: Swift.Error {
	case responseTooLarge
	case timedOut
}

private extension Duration {
	var timeInterval: TimeInterval {
		let components = self.components
		return Double(components.seconds) + Double(components.attoseconds) / 1_000_000_000_000_000_000
	}
}
