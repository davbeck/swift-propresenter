import Foundation
import Testing

@testable import ProPresenter

struct LiveDiscoveryTests {
	@Test(.enabled(if: ProcessInfo.processInfo.environment["PROPRESENTER_INTEGRATION_TESTS"] == "1"))
	func discoversRunningProPresenter() async throws {
		let hosts = try await ProPresenterDiscovery.discover(
			for: .seconds(3),
			validationTimeout: .seconds(1)
		)
		for host in hosts {
			print("Discovered \(host.name) at \(host.baseURL) via \(host.discoverySources)")
		}

		#expect(!hosts.isEmpty)
		#expect(hosts.allSatisfy { $0.hostDescription.hasPrefix("ProPresenter") })
	}
}
