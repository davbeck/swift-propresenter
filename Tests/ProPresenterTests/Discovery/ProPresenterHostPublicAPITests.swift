import Foundation
import ProPresenter
import Testing

struct ProPresenterHostPublicAPITests {
	@Test func publicHostAPI() throws {
		let baseURL = try #require(URL(string: "http://friday.local:50001"))
		let host = ProPresenterHost(
			name: "Friday",
			baseURL: baseURL,
			platform: "mac",
			osVersion: "26.5.2",
			hostDescription: "ProPresenter 21.4",
			apiVersion: "v1",
			discoverySources: [.bonjour]
		)

		#expect(host.id == baseURL)
		#expect(host.discoverySources == [.bonjour])
	}
}
