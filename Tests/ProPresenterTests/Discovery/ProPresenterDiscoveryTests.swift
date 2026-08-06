import Foundation
import Testing

@testable import ProPresenter

struct ProPresenterDiscoveryTests {
	@Test func endpointBuildsURLsForHostnamesAndIPv6() throws {
		let hostname = try #require(DiscoveryEndpoint(host: "Friday.Local.", port: 50_001))
		let ipv6 = try #require(DiscoveryEndpoint(host: "fe80::1%en0", port: 50_001))

		#expect(hostname.baseURL?.absoluteString == "http://friday.local:50001")
		#expect(ipv6.baseURL?.absoluteString == "http://[fe80::1%25en0]:50001")
		#expect(ipv6.versionURL?.absoluteString == "http://[fe80::1%25en0]:50001/version")
	}

	@Test func endpointRejectsURLInjectionAndInvalidHosts() {
		let invalidHosts = [
			"::1]:9999/foo?[",
			"friday.local:9999",
			"friday.local/path",
			"friday.local?query",
			"friday.local#fragment",
			"user@friday.local",
			"[fe80::1%25en0]",
			"fri\nday.local",
		]

		for host in invalidHosts {
			#expect(DiscoveryEndpoint(host: host, port: 50_001) == nil)
		}
	}

	@Test func validatesVersionResponses() throws {
		let endpoint = try #require(DiscoveryEndpoint(host: "192.168.4.38", port: 50_001))
		let data = Data(
			#"{"name":"Friday","platform":"mac","os_version":"26.5.2","host_description":"ProPresenter 21.4","api_version":"v1"}"#.utf8
		)
		let validator = ProPresenterHostValidator()

		let host = try #require(
			validator.makeHost(from: data, statusCode: 200, endpoint: endpoint, sources: [.multicast])
		)

		#expect(host.name == "Friday")
		#expect(host.baseURL.absoluteString == "http://192.168.4.38:50001")
		#expect(host.hostDescription == "ProPresenter 21.4")
		#expect(host.discoverySources == [.multicast])
		#expect(validator.makeHost(from: data, statusCode: 404, endpoint: endpoint, sources: []) == nil)
	}

	@Test func rejectsNonProPresenterVersionResponses() throws {
		let endpoint = try #require(DiscoveryEndpoint(host: "192.168.4.38", port: 50_001))
		let data = Data(
			#"{"name":"Other","platform":"mac","os_version":"1","host_description":"Another App","api_version":"v1"}"#.utf8
		)

		#expect(
			ProPresenterHostValidator().makeHost(
				from: data,
				statusCode: 200,
				endpoint: endpoint,
				sources: [.bonjour]
			) == nil
		)
	}

	@Test func rejectsOversizedVersionResponses() throws {
		let endpoint = try #require(DiscoveryEndpoint(host: "192.168.4.38", port: 50_001))
		var data = Data(
			#"{"name":"Friday","platform":"mac","os_version":"26.5.2","host_description":"ProPresenter 21.4","api_version":"v1"}"#.utf8
		)
		data.append(Data(repeating: 0x20, count: ProPresenterHostValidator.maximumResponseBytes))

		#expect(
			ProPresenterHostValidator().makeHost(
				from: data,
				statusCode: 200,
				endpoint: endpoint,
				sources: [.bonjour]
			) == nil
		)
	}

	@Test func mergesDuplicateCandidatesAndSources() async throws {
		let endpoint = try #require(DiscoveryEndpoint(host: "192.168.4.38", port: 50_001))
		let coordinator = DiscoveryCoordinator(
			sources: [
				TestCandidateSource(
					name: "Bonjour",
					isNetworkSource: true,
					report: DiscoverySourceReport(
						candidates: [DiscoveryCandidate(endpoint: endpoint, source: .bonjour)],
						becameReady: true
					)
				),
				TestCandidateSource(
					name: "multicast",
					isNetworkSource: true,
					report: DiscoverySourceReport(
						candidates: [DiscoveryCandidate(endpoint: endpoint, source: .multicast)],
						becameReady: true
					)
				),
			],
			validator: TestCandidateValidator()
		)

		let hosts = try await coordinator.discover(for: .zero, validationTimeout: .seconds(1))

		#expect(hosts.count == 1)
		#expect(hosts.first?.discoverySources == [.bonjour, .multicast])
	}

	@Test func reportsWhenAllNetworkSourcesAreUnavailable() async throws {
		let coordinator = DiscoveryCoordinator(
			sources: [
				TestCandidateSource(
					name: "Bonjour",
					isNetworkSource: true,
					report: DiscoverySourceReport(failures: ["permission denied"])
				),
				TestCandidateSource(
					name: "multicast",
					isNetworkSource: true,
					report: DiscoverySourceReport(failures: ["permission denied"])
				),
			],
			validator: TestCandidateValidator()
		)

		do {
			_ = try await coordinator.discover(for: .zero, validationTimeout: .seconds(1))
			Issue.record("Expected discovery to report unavailable network sources")
		} catch let error as ProPresenterDiscoveryError {
			#expect(error.failures == [
				"Bonjour: permission denied",
				"multicast: permission denied",
			])
		}
	}

	@Test func reportsWhenNetworkSourcesNeverBecomeReady() async throws {
		let coordinator = DiscoveryCoordinator(
			sources: [
				TestCandidateSource(
					name: "Bonjour",
					isNetworkSource: true,
					report: DiscoverySourceReport()
				),
			],
			validator: TestCandidateValidator()
		)

		do {
			_ = try await coordinator.discover(for: .zero, validationTimeout: .seconds(1))
			Issue.record("Expected discovery to report a source that never became ready")
		} catch let error as ProPresenterDiscoveryError {
			#expect(error.failures == ["Bonjour: did not become ready"])
		}
	}

	@Test func anEmptyReadyNetworkReturnsNoHosts() async throws {
		let coordinator = DiscoveryCoordinator(
			sources: [
				TestCandidateSource(
					name: "Bonjour",
					isNetworkSource: true,
					report: DiscoverySourceReport(becameReady: true)
				),
			],
			validator: TestCandidateValidator()
		)

		let hosts = try await coordinator.discover(for: .zero, validationTimeout: .seconds(1))

		#expect(hosts.isEmpty)
	}

	@Test func capsCandidatesAndValidationConcurrency() async throws {
		let candidates = try (1 ... 300).map { port in
			DiscoveryCandidate(
				endpoint: try #require(DiscoveryEndpoint(host: "127.0.0.1", port: UInt16(port))),
				source: .bonjour
			)
		}
		let validator = TrackingCandidateValidator()
		let coordinator = DiscoveryCoordinator(
			sources: [
				TestCandidateSource(
					name: "Bonjour",
					isNetworkSource: true,
					report: DiscoverySourceReport(candidates: candidates, becameReady: true)
				),
			],
			validator: validator
		)

		let hosts = try await coordinator.discover(for: .zero, validationTimeout: .seconds(1))
		let counts = await validator.counts()

		#expect(hosts.isEmpty)
		#expect(counts.total == 256)
		#expect(counts.maximumActive <= 16)
		#expect(counts.maximumActive > 1)
	}

	@Test func validationHonorsDeadlineAndCancellation() async throws {
		let configuration = URLSessionConfiguration.ephemeral
		configuration.protocolClasses = [HangingURLProtocol.self]
		let session = URLSession(configuration: configuration)
		defer { session.invalidateAndCancel() }

		let endpoint = try #require(DiscoveryEndpoint(host: "127.0.0.1", port: 50_001))
		let validator = ProPresenterHostValidator(session: session)
		let clock = ContinuousClock()
		let start = clock.now
		let host = try await validator.validate(endpoint, sources: [.bonjour], timeout: .milliseconds(100))

		#expect(host == nil)
		#expect(start.duration(to: clock.now) < .seconds(1))

		let task = Task {
			try await validator.validate(endpoint, sources: [.bonjour], timeout: .seconds(5))
		}
		try await Task.sleep(for: .milliseconds(50))
		task.cancel()

		await #expect(throws: CancellationError.self) {
			try await task.value
		}
	}

	@Test func validationSessionDelegateRejectsRedirects() async throws {
		let url = try #require(URL(string: "http://127.0.0.1:50001/version"))
		let redirectedURL = try #require(URL(string: "http://127.0.0.1:9999/other"))
		let response = try #require(
			HTTPURLResponse(
				url: url,
				statusCode: 302,
				httpVersion: nil,
				headerFields: ["Location": redirectedURL.absoluteString]
			)
		)
		let session = URLSession(configuration: .ephemeral)
		defer { session.invalidateAndCancel() }
		let task = session.dataTask(with: url)
		let request = URLRequest(url: redirectedURL)

		let followedRequest = await withCheckedContinuation { continuation in
			ProPresenterValidationSessionDelegate().urlSession(
				session,
				task: task,
				willPerformHTTPRedirection: response,
				newRequest: request
			) {
					continuation.resume(returning: $0)
				}
		}

		#expect(followedRequest == nil)
	}
}

private struct TestCandidateSource: DiscoveryCandidateSource {
	var name: String
	var isNetworkSource: Bool
	var report: DiscoverySourceReport

	func report(for _: Duration) async throws -> DiscoverySourceReport {
		report
	}
}

private struct TestCandidateValidator: DiscoveryCandidateValidating {
	func validate(
		_ endpoint: DiscoveryEndpoint,
		sources: Set<ProPresenterHost.DiscoverySource>,
		timeout _: Duration
	) async throws -> ProPresenterHost? {
		guard let baseURL = endpoint.baseURL else { return nil }

		return ProPresenterHost(
			name: "Friday",
			baseURL: baseURL,
			platform: "mac",
			osVersion: "26.5.2",
			hostDescription: "ProPresenter 21.4",
			apiVersion: "v1",
			discoverySources: sources
		)
	}
}

private actor TrackingCandidateValidator: DiscoveryCandidateValidating {
	private var active = 0
	private var maximumActive = 0
	private var total = 0

	func validate(
		_: DiscoveryEndpoint,
		sources _: Set<ProPresenterHost.DiscoverySource>,
		timeout _: Duration
	) async throws -> ProPresenterHost? {
		active += 1
		total += 1
		maximumActive = max(maximumActive, active)
		try await Task.sleep(for: .milliseconds(5))
		active -= 1
		return nil
	}

	func counts() -> (total: Int, maximumActive: Int) {
		(total, maximumActive)
	}
}

private final class HangingURLProtocol: URLProtocol, @unchecked Sendable {
	override class func canInit(with _: URLRequest) -> Bool {
		true
	}

	override class func canonicalRequest(for request: URLRequest) -> URLRequest {
		request
	}

	override func startLoading() {}

	override func stopLoading() {}
}
