import Foundation
import Network

struct BonjourCandidateSource: DiscoveryCandidateSource {
	static let serviceTypes = ["_proapiv1ws._tcp", "_pro7proremote._tcp", "_pro7stagedsply._tcp"]
	var serviceType: String
	var name: String { "Bonjour (\(serviceType))" }
	let isNetworkSource = true

	func run(_ update: @escaping @Sendable (Set<DiscoveryCandidate>) -> Void) async throws {
		let parameters = NWParameters()
		parameters.includePeerToPeer = true
		try await NetworkBrowser(for: .bonjour(serviceType, domain: "local."), using: parameters).run { endpoints in
			update(Set(endpoints.map { DiscoveryCandidate(endpoint: $0.nwEndpoint, source: .bonjour) }))
		}
	}
}

struct MulticastCandidateSource: DiscoveryCandidateSource {
	let name = "multicast"
	let isNetworkSource = true

	func run(_ update: @escaping @Sendable (Set<DiscoveryCandidate>) -> Void) async throws {
		let session = try MulticastDiscoverySession()
		let (stream, continuation) = AsyncThrowingStream<Set<DiscoveryCandidate>, any Error>.makeStream(
			bufferingPolicy: .bufferingNewest(1)
		)
		session.start(continuation)
		defer { session.stop() }
		for try await candidates in stream { update(candidates) }
		try Task.checkCancellation()
	}
}

/// All mutable state is confined to `queue`.
private final class MulticastDiscoverySession: Sendable {
	private let connectionGroup: NWConnectionGroup
	private let queue = DispatchQueue(label: "swift-propresenter.multicast")
	private let timer: DispatchSourceTimer

	init() throws {
		let group = try NWMulticastGroup(for: [.hostPort(host: "224.0.0.90", port: 18_514)])
		let parameters = NWParameters.udp
		parameters.allowLocalEndpointReuse = true
		parameters.includePeerToPeer = true
		connectionGroup = NWConnectionGroup(with: group, using: parameters)
		timer = DispatchSource.makeTimerSource(queue: queue)
	}

	func start(_ continuation: AsyncThrowingStream<Set<DiscoveryCandidate>, any Error>.Continuation) {
		queue.sync {
			let state = MulticastAdvertisements()
			connectionGroup.stateUpdateHandler = { status in
				if case let .failed(error) = status { continuation.finish(throwing: error) }
			}
			connectionGroup.setReceiveHandler(maximumMessageSize: 65_535) { message, content, _ in
				guard let content, let device = try? ProPresenterDiscoveryPacket.decode(content),
					let remote = message.remoteEndpoint,
					let endpoint = DiscoveryEndpoint(networkEndpoint: remote, portOverride: device.port)
				else { return }
				let candidate = DiscoveryCandidate(endpoint: .hostPort(
					host: NWEndpoint.Host(endpoint.host), port: NWEndpoint.Port(rawValue: endpoint.port)!
				), source: .multicast)
				let previous = Set(state.lastSeen.keys)
				state.lastSeen[candidate] = .now
				if Set(state.lastSeen.keys) != previous { continuation.yield(Set(state.lastSeen.keys)) }
			}
			timer.setEventHandler {
				let previous = Set(state.lastSeen.keys)
				state.lastSeen = state.lastSeen.filter { $0.value.duration(to: .now) < .seconds(15) }
				if Set(state.lastSeen.keys) != previous { continuation.yield(Set(state.lastSeen.keys)) }
			}
			timer.schedule(deadline: .now() + 5, repeating: 5)
			timer.resume()
			connectionGroup.start(queue: queue)
		}
	}

	func stop() {
		queue.sync {
			timer.cancel()
			connectionGroup.stateUpdateHandler = nil
			connectionGroup.setReceiveHandler(handler: nil)
			connectionGroup.cancel()
		}
	}
}

// Accessed exclusively by the multicast session's serial queue.
private final class MulticastAdvertisements: @unchecked Sendable {
	var lastSeen: [DiscoveryCandidate: ContinuousClock.Instant] = [:]
}

struct LocalPreferencesCandidateSource: DiscoveryCandidateSource {
	let name = "local preferences"
	let isNetworkSource = false

	func run(_ update: @escaping @Sendable (Set<DiscoveryCandidate>) -> Void) async throws {
		var previous: Set<DiscoveryCandidate>?
		while true {
			let candidates = Self.candidates()
			if candidates != previous {
				update(candidates)
				previous = candidates
			}
			try await Task.sleep(for: .seconds(5))
		}
	}

	private static func candidates() -> Set<DiscoveryCandidate> {
		guard let preferences = UserDefaults(suiteName: "com.renewedvision.propresenter"),
			preferences.bool(forKey: "networkEnabled"),
			let port = UInt16(exactly: preferences.integer(forKey: "networkPort")), port > 0
		else { return [] }
		return [DiscoveryCandidate(
			endpoint: .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!),
			source: .localPreferences
		)]
	}
}
