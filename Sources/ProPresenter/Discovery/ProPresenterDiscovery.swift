import Foundation
import Network

/// An error that prevented all local-network discovery mechanisms from starting.
public struct ProPresenterDiscoveryError: Swift.Error, CustomStringConvertible, Sendable {
	/// Descriptions reported by the unavailable discovery mechanisms.
	public let failures: [String]

	public var description: String {
		"ProPresenter discovery was unavailable: \(failures.joined(separator: "; "))"
	}

	public init(failures: [String]) {
		self.failures = failures
	}
}

/// Finds running ProPresenter instances on the local network.
public enum ProPresenterDiscovery {
	/// Discovers and validates the ProPresenter instances currently available.
	///
	/// Discovery concurrently listens for ProPresenter multicast packets, browses
	/// the known ProPresenter Bonjour services, and checks the current macOS user's
	/// local ProPresenter settings. Every returned endpoint is verified using the
	/// unversioned `GET /version` API before it is returned.
	///
	/// - Parameters:
	///   - duration: How long multicast and Bonjour discovery should remain active.
	///   - validationTimeout: The timeout for each `GET /version` request.
	/// - Returns: Validated hosts, sorted by name and URL.
	public static func discover(
		for duration: Duration = .seconds(5),
		validationTimeout: Duration = .seconds(2)
	) async throws -> [ProPresenterHost] {
		try await DiscoveryCoordinator(
			sources: [
				BonjourCandidateSource(),
				MulticastCandidateSource(),
				LocalPreferencesCandidateSource(),
			],
			validator: ProPresenterHostValidator()
		).discover(for: duration, validationTimeout: validationTimeout)
	}
}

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
			host = address.debugDescription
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

struct DiscoveryCandidate: Sendable {
	var endpoint: DiscoveryEndpoint
	var source: ProPresenterHost.DiscoverySource
}

struct DiscoverySourceReport: Sendable {
	var candidates: [DiscoveryCandidate] = []
	var failures: [String] = []
	var becameReady = false

	mutating func merge(_ report: Self) {
		candidates.append(contentsOf: report.candidates)
		failures.append(contentsOf: report.failures)
		becameReady = becameReady || report.becameReady
	}
}

protocol DiscoveryCandidateSource: Sendable {
	var name: String { get }
	var isNetworkSource: Bool { get }

	func report(for duration: Duration) async throws -> DiscoverySourceReport
}

protocol DiscoveryCandidateValidating: Sendable {
	func validate(
		_ endpoint: DiscoveryEndpoint,
		sources: Set<ProPresenterHost.DiscoverySource>,
		timeout: Duration
	) async throws -> ProPresenterHost?
}

struct DiscoveryCoordinator: Sendable {
	private let maximumCandidateCount = 256
	private let maximumConcurrentValidations = 16

	var sources: [any DiscoveryCandidateSource]
	var validator: any DiscoveryCandidateValidating

	func discover(for duration: Duration, validationTimeout: Duration) async throws -> [ProPresenterHost] {
		try Task.checkCancellation()
		let outcomes = try await withThrowingTaskGroup(of: DiscoverySourceOutcome.self) { group in
			for source in sources {
				group.addTask {
					do {
						return DiscoverySourceOutcome(
							name: source.name,
							isNetworkSource: source.isNetworkSource,
							report: try await source.report(for: duration)
						)
					} catch is CancellationError {
						throw CancellationError()
					} catch {
						return DiscoverySourceOutcome(
							name: source.name,
							isNetworkSource: source.isNetworkSource,
							report: DiscoverySourceReport(failures: [String(describing: error)])
						)
					}
				}
			}

			return try await group.reduce(into: []) { $0.append($1) }
		}

		try Task.checkCancellation()

		var candidates: [DiscoveryEndpoint: Set<ProPresenterHost.DiscoverySource>] = [:]
		for outcome in outcomes.sorted(by: { $0.name < $1.name }) {
			for candidate in outcome.report.candidates {
				if candidates[candidate.endpoint] != nil || candidates.count < maximumCandidateCount {
					candidates[candidate.endpoint, default: []].insert(candidate.source)
				}
			}
		}

		let hosts: [ProPresenterHost] = try await withThrowingTaskGroup(of: ProPresenterHost?.self) { group in
			let validations = candidates.sorted {
				if $0.key.host == $1.key.host {
					return $0.key.port < $1.key.port
				}
				return $0.key.host < $1.key.host
			}
			var nextValidation = 0

			while nextValidation < min(maximumConcurrentValidations, validations.count) {
				let (endpoint, sources) = validations[nextValidation]
				group.addTask {
					try await validator.validate(endpoint, sources: sources, timeout: validationTimeout)
				}
				nextValidation += 1
			}

			var hosts: [ProPresenterHost] = []
			while let host = try await group.next() {
				if let host {
					hosts.append(host)
				}

				if nextValidation < validations.count {
					let (endpoint, sources) = validations[nextValidation]
					group.addTask {
						try await validator.validate(endpoint, sources: sources, timeout: validationTimeout)
					}
					nextValidation += 1
				}
			}
			return hosts
		}
		try Task.checkCancellation()

		if hosts.isEmpty {
			let readyNetworkSource = outcomes.contains { $0.isNetworkSource && $0.report.becameReady }
			var failures = outcomes
				.filter(\.isNetworkSource)
				.flatMap { outcome in
					outcome.report.failures.map { "\(outcome.name): \($0)" }
				}
			if !readyNetworkSource {
				failures.append(contentsOf: outcomes
					.filter { $0.isNetworkSource && $0.report.failures.isEmpty }
					.map { "\($0.name): did not become ready" })
			}
			failures.sort()

			if !readyNetworkSource {
				throw ProPresenterDiscoveryError(failures: failures)
			}
		}

		return hosts.sorted {
			let nameComparison = $0.name.localizedCaseInsensitiveCompare($1.name)
			if nameComparison == .orderedSame {
				return $0.baseURL.absoluteString < $1.baseURL.absoluteString
			}
			return nameComparison == .orderedAscending
		}
	}
}

private struct DiscoverySourceOutcome: Sendable {
	var name: String
	var isNetworkSource: Bool
	var report: DiscoverySourceReport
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
