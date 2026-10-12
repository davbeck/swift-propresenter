import Foundation
import Network
import Testing

@testable import ProPresenter

struct LiveDiscoveryTests {
	@Test(.enabled(if: ProcessInfo.processInfo.environment["PROPRESENTER_INTEGRATION_TESTS"] == "1"))
	func discoversRunningProPresenter() async throws {
		try await withThrowingTaskGroup(of: ProPresenterHost.self) { group in
			group.addTask {
				try await ProPresenterDiscovery().run { hosts in
					guard let host = hosts.first else { return .continue }
					return .finish(host)
				}
			}
			group.addTask {
				try await Task.sleep(for: .seconds(10))
				throw LiveDiscoveryError.timedOut
			}
			defer { group.cancelAll() }
			let host = try #require(try await group.next())
			print("Discovered \(host.name) at \(host.baseURL) via \(host.discoverySources)")
			#expect(host.hostDescription.hasPrefix("ProPresenter"))
		}
	}

	@Test(.enabled(if: ProcessInfo.processInfo.environment["PROPRESENTER_INTEGRATION_TESTS"] == "1"))
	func bonjourPublishesAdditionsAndRemovals() async throws {
		let listener = try NWListener(using: .tcp)
		listener.service = NWListener.Service(name: "Discovery test \(UUID())", type: "_proapiv1ws._tcp")
		listener.newConnectionHandler = { connection in
			connection.start(queue: .global())
			connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { _, _, _, _ in
				let body = #"{"name":"Discovery test","platform":"mac","os_version":"26","host_description":"ProPresenter test","api_version":"v1"}"#
				let response = "HTTP/1.1 200 OK\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n" + body
				connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
			}
		}
		listener.start(queue: .global())
		defer { listener.cancel() }
		try await withThrowingTaskGroup(of: Void.self) { group in
			group.addTask {
				let state = BonjourTestState(listener: listener)
				let _: Void = try await DiscoveryCoordinator(
					sources: [BonjourCandidateSource(serviceType: "_proapiv1ws._tcp")],
					validator: ProPresenterHostValidator()
				).run { hosts in await state.update(hosts) }
				#expect(await state.appeared)
			}
			group.addTask {
				try await Task.sleep(for: .seconds(10))
				throw LiveDiscoveryError.timedOut
			}
			defer { group.cancelAll() }
			try await group.next()
		}
	}
}

private enum LiveDiscoveryError: Error { case timedOut }

private actor BonjourTestState {
	let listener: NWListener
	var appeared = false
	init(listener: NWListener) { self.listener = listener }
	func update(_ hosts: [ProPresenterHost]) -> ProPresenterDiscovery.RunResult<Void> {
		if hosts.contains(where: { $0.name == "Discovery test" }) {
			appeared = true
			listener.cancel()
		} else if appeared {
			return .finish(())
		}
		return .continue
	}
}
