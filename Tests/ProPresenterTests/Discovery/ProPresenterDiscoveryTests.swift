import Foundation
import Network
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

	@Test func scopedIPv4AddressesProduceUsableHTTPURLs() throws {
		let address = try #require(IPv4Address("127.0.0.1%lo0"))
		let endpoint = try #require(DiscoveryEndpoint(networkEndpoint: .hostPort(host: .ipv4(address), port: 50_001)))
		#expect(endpoint.versionURL?.absoluteString == "http://127.0.0.1:50001/version")
		#expect(DiscoveryEndpoint(host: "127.0.0.1%lo0", port: 50_001)?.baseURL == endpoint.baseURL)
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
