import Foundation
import ProPresenter
import Testing

struct ProPresenterHostPublicAPITests {
	@Test @MainActor func browserSupportsAnActorIsolatedHandler() async throws {
		var snapshots: [[ProPresenterHost]] = []
		let value: String = try await ProPresenterDiscovery().run { hosts in
			snapshots.append(hosts)
			return .finish("finished")
		}
		#expect(value == "finished")
		#expect(snapshots == [[]])
	}

	@Test @MainActor func continuousBrowserPropagatesHandlerErrors() async {
		var snapshots: [[ProPresenterHost]] = []
		await #expect(throws: HandlerError.self) {
			try await ProPresenterDiscovery().run { hosts -> Void in
				snapshots.append(hosts)
				throw HandlerError.finished
			}
		}
		#expect(snapshots == [[]])
	}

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

private enum HandlerError: Error { case finished }
