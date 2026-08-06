import Foundation
import Network

struct BonjourCandidateSource: DiscoveryCandidateSource {
	let name = "Bonjour"
	let isNetworkSource = true

	private let serviceTypes = [
		"_proapiv1ws._tcp",
		"_pro7proremote._tcp",
		"_pro7stagedsply._tcp",
	]

	func report(for duration: Duration) async throws -> DiscoverySourceReport {
		try await withThrowingTaskGroup(of: DiscoverySourceReport.self) { group in
			for serviceType in serviceTypes {
				group.addTask {
					let session = BonjourBrowseSession(serviceType: serviceType)
					session.start()

					do {
						try await Task.sleep(for: duration)
					} catch {
						_ = session.stopAndReport()
						throw error
					}

					return session.stopAndReport()
				}
			}

			return try await group.reduce(into: DiscoverySourceReport()) { $0.merge($1) }
		}
	}
}

private final class BonjourBrowseSession: @unchecked Sendable {
	private static let maximumEndpoints = 64

	private let browser: NWBrowser
	private let queue: DispatchQueue

	private var becameReady = false
	private var candidates: Set<DiscoveryEndpoint> = []
	private var connections: [NWEndpoint: NWConnection] = [:]
	private var failures: Set<String> = []
	private var seenEndpoints: Set<NWEndpoint> = []

	init(serviceType: String) {
		let parameters = NWParameters()
		parameters.includePeerToPeer = true

		self.browser = NWBrowser(
			for: .bonjour(type: serviceType, domain: "local."),
			using: parameters
		)
		self.queue = DispatchQueue(label: "swift-propresenter.bonjour.\(serviceType)")
	}

	func start() {
		queue.sync {
			browser.stateUpdateHandler = { [weak self] state in
				guard let self else { return }

				switch state {
				case .ready:
					becameReady = true
				case let .waiting(error), let .failed(error):
					failures.insert(String(describing: error))
				case .setup, .cancelled:
					break
				@unknown default:
					break
				}
			}

			browser.browseResultsChangedHandler = { [weak self] _, changes in
				guard let self else { return }

				for change in changes {
					switch change {
					case let .added(result):
						resolve(result.endpoint)
					case let .changed(old: _, new: result, flags: _):
						resolve(result.endpoint)
					case .identical, .removed:
						break
					@unknown default:
						break
					}
				}
			}

			browser.start(queue: queue)
		}
	}

	func stopAndReport() -> DiscoverySourceReport {
		queue.sync {
			browser.stateUpdateHandler = nil
			browser.browseResultsChangedHandler = nil
			browser.cancel()

			for connection in connections.values {
				connection.stateUpdateHandler = nil
				connection.cancel()
			}
			connections.removeAll()

			return DiscoverySourceReport(
				candidates: candidates.map { DiscoveryCandidate(endpoint: $0, source: .bonjour) },
				failures: failures.sorted(),
				becameReady: becameReady
			)
		}
	}

	private func resolve(_ endpoint: NWEndpoint) {
		guard seenEndpoints.count < Self.maximumEndpoints else { return }
		guard seenEndpoints.insert(endpoint).inserted else { return }

		let connection = NWConnection(to: endpoint, using: .tcp)
		connections[endpoint] = connection
		connection.stateUpdateHandler = { [weak self, weak connection] state in
			guard let self, let connection else { return }

			switch state {
			case .ready:
				if
					let endpoint = connection.currentPath?.remoteEndpoint,
					let endpoint = DiscoveryEndpoint(networkEndpoint: endpoint)
				{
					candidates.insert(endpoint)
				}
				finishResolving(endpoint)
			case .failed, .cancelled:
				finishResolving(endpoint)
			case .setup, .preparing, .waiting:
				break
			@unknown default:
				break
			}
		}
		connection.start(queue: queue)
	}

	private func finishResolving(_ endpoint: NWEndpoint) {
		guard let connection = connections.removeValue(forKey: endpoint) else { return }
		connection.stateUpdateHandler = nil
		connection.cancel()
	}
}

struct MulticastCandidateSource: DiscoveryCandidateSource {
	let name = "multicast"
	let isNetworkSource = true

	func report(for duration: Duration) async throws -> DiscoverySourceReport {
		let session = try MulticastDiscoverySession()
		session.start()

		do {
			try await Task.sleep(for: duration)
		} catch {
			_ = session.stopAndReport()
			throw error
		}

		return session.stopAndReport()
	}
}

private final class MulticastDiscoverySession: @unchecked Sendable {
	private static let maximumEndpoints = 128
	private static let maximumPackets = 256
	private static let maximumPacketBytes = 1_048_576

	private let connectionGroup: NWConnectionGroup
	private let queue = DispatchQueue(label: "swift-propresenter.multicast")

	private var becameReady = false
	private var candidates: Set<DiscoveryEndpoint> = []
	private var failures: Set<String> = []
	private var packetBudget = MulticastPacketBudget(
		maximumPackets: maximumPackets,
		maximumBytes: maximumPacketBytes
	)

	init() throws {
		let port = NWEndpoint.Port(rawValue: 18_514)!
		let multicastGroup = try NWMulticastGroup(for: [
			.hostPort(host: "224.0.0.90", port: port),
		])
		let parameters = NWParameters.udp
		parameters.allowLocalEndpointReuse = true
		parameters.includePeerToPeer = true

		self.connectionGroup = NWConnectionGroup(with: multicastGroup, using: parameters)
	}

	func start() {
		queue.sync {
			connectionGroup.stateUpdateHandler = { [weak self] state in
				guard let self else { return }

				switch state {
				case .ready:
					becameReady = true
				case let .waiting(error), let .failed(error):
					failures.insert(String(describing: error))
				case .setup, .cancelled:
					break
				@unknown default:
					break
				}
			}

			connectionGroup.setReceiveHandler(maximumMessageSize: 65_535) { [weak self] message, content, _ in
				guard let self, let content else { return }
				guard packetBudget.consume(byteCount: content.count) else {
					connectionGroup.setReceiveHandler(handler: nil)
					return
				}
				if packetBudget.isExhausted {
					connectionGroup.setReceiveHandler(handler: nil)
				}
				guard let device = try? ProPresenterDiscoveryPacket.decode(content) else { return }
				guard candidates.count < Self.maximumEndpoints else { return }

				if
					let remoteEndpoint = message.remoteEndpoint,
					let endpoint = DiscoveryEndpoint(networkEndpoint: remoteEndpoint, portOverride: device.port)
				{
					candidates.insert(endpoint)
				}
			}

			connectionGroup.start(queue: queue)
		}
	}

	func stopAndReport() -> DiscoverySourceReport {
		queue.sync {
			connectionGroup.stateUpdateHandler = nil
			connectionGroup.setReceiveHandler(handler: nil)
			connectionGroup.cancel()

			return DiscoverySourceReport(
				candidates: candidates.map { DiscoveryCandidate(endpoint: $0, source: .multicast) },
				failures: failures.sorted(),
				becameReady: becameReady
			)
		}
	}
}

struct MulticastPacketBudget: Sendable {
	private(set) var remainingPackets: Int
	private(set) var remainingBytes: Int

	var isExhausted: Bool {
		remainingPackets == 0 || remainingBytes == 0
	}

	init(maximumPackets: Int, maximumBytes: Int) {
		self.remainingPackets = max(0, maximumPackets)
		self.remainingBytes = max(0, maximumBytes)
	}

	mutating func consume(byteCount: Int) -> Bool {
		guard byteCount >= 0, remainingPackets > 0, byteCount <= remainingBytes else {
			remainingPackets = 0
			remainingBytes = 0
			return false
		}

		remainingPackets -= 1
		remainingBytes -= byteCount
		return true
	}
}

struct LocalPreferencesCandidateSource: DiscoveryCandidateSource {
	let name = "local preferences"
	let isNetworkSource = false

	private let applicationID = "com.renewedvision.propresenter"

	func report(for _: Duration) async throws -> DiscoverySourceReport {
		guard let preferences = UserDefaults(suiteName: applicationID) else {
			return DiscoverySourceReport(becameReady: true)
		}
		guard preferences.bool(forKey: "networkEnabled") else {
			return DiscoverySourceReport(becameReady: true)
		}

		let port = preferences.integer(forKey: "networkPort")
		guard let port = UInt16(exactly: port), port > 0 else {
			return DiscoverySourceReport(becameReady: true)
		}
		guard let endpoint = DiscoveryEndpoint(host: "127.0.0.1", port: port) else {
			return DiscoverySourceReport(becameReady: true)
		}

		return DiscoverySourceReport(
			candidates: [DiscoveryCandidate(endpoint: endpoint, source: .localPreferences)],
			becameReady: true
		)
	}
}
