import Foundation
import Network

struct DiscoveryCandidate: Hashable, Sendable {
	var endpoint: NWEndpoint
	var source: ProPresenterHost.DiscoverySource
}

protocol DiscoveryCandidateSource: Sendable {
	var name: String { get }
	var isNetworkSource: Bool { get }
	func run(_ update: @escaping @Sendable (Set<DiscoveryCandidate>) -> Void) async throws
}

protocol DiscoveryCandidateValidating: Sendable {
	func validate(_ candidate: DiscoveryCandidate) async throws -> ProPresenterHost?
}

struct DiscoveryCoordinator: Sendable {
	var sources: [any DiscoveryCandidateSource]
	var validator: any DiscoveryCandidateValidating
	var refreshInterval: Duration = .seconds(5)

	private enum Event: Sendable {
		case snapshot(Int, Set<DiscoveryCandidate>)
		case failed(Int, any Error)
		case validated(DiscoveryCandidate, UUID, ProPresenterHost?)
		case refresh
		case validationFailed(any Error)
	}

	func run<Value: Sendable>(
		@_inheritActorContext _ handler: @escaping @isolated(any) @Sendable ([ProPresenterHost]) async throws -> ProPresenterDiscovery.RunResult<Value>
	) async throws -> Value {
		try Task.checkCancellation()
		return try await withThrowingDiscardingTaskGroup { group in
			let (events, continuation) = AsyncStream<Event>.makeStream()
			defer {
				group.cancelAll()
				continuation.finish()
			}
			for (index, source) in sources.enumerated() {
				group.addTask {
					do {
						try await source.run { continuation.yield(.snapshot(index, $0)) }
					} catch {
						if !Task.isCancelled { continuation.yield(.failed(index, error)) }
					}
				}
			}
			group.addTask {
				while !Task.isCancelled {
					do { try await Task.sleep(for: refreshInterval) } catch { return }
					continuation.yield(.refresh)
				}
			}

			var snapshots: [Int: Set<DiscoveryCandidate>] = [:]
			var failures: [Int: any Error] = [:]
			var generations: [DiscoveryCandidate: UUID] = [:]
			var validated: [DiscoveryCandidate: ProPresenterHost] = [:]
			var pending: Set<DiscoveryCandidate> = []
			var inFlight: Set<DiscoveryCandidate> = []
			var lastHosts: [ProPresenterHost] = []
			if case let .finish(value) = try await handler([]) { return value }

			for await event in events {
				try Task.checkCancellation()
				switch event {
				case let .snapshot(index, candidates):
					snapshots[index] = candidates
				case let .failed(index, error):
					failures[index] = error
					snapshots[index] = []
					let networkSources = sources.indices.filter { sources[$0].isNetworkSource }
					if networkSources.allSatisfy({ failures[$0] != nil }) {
						throw ProPresenterDiscoveryError(failures: networkSources.map {
							.init(source: sources[$0].name, underlyingError: failures[$0]!)
						})
					}
				case let .validated(candidate, generation, host):
					inFlight.remove(candidate)
					if generations[candidate] == generation { validated[candidate] = host }
				case let .validationFailed(error):
					throw error
				case .refresh:
					pending.formUnion(generations.keys)
				}

				let candidates = snapshots.values.reduce(into: Set<DiscoveryCandidate>()) { $0.formUnion($1) }
				for candidate in Set(generations.keys).subtracting(candidates) {
					generations[candidate] = nil
					validated[candidate] = nil
					pending.remove(candidate)
				}
				for candidate in candidates where generations[candidate] == nil {
					generations[candidate] = UUID()
					pending.insert(candidate)
				}
				while inFlight.count < 16, let candidate = pending.first(where: { !inFlight.contains($0) }) {
					pending.remove(candidate)
					inFlight.insert(candidate)
					let generation = generations[candidate]!
					group.addTask {
						do {
							let host = try await validator.validate(candidate)
							continuation.yield(.validated(candidate, generation, host))
						} catch {
							continuation.yield(.validationFailed(error))
						}
					}
				}

				let hosts = Self.hosts(from: validated)
				if hosts != lastHosts {
					lastHosts = hosts
					if case let .finish(value) = try await handler(hosts) { return value }
				}
			}
			throw CancellationError()
		}
	}

	private static func hosts(from validated: [DiscoveryCandidate: ProPresenterHost]) -> [ProPresenterHost] {
		Dictionary(grouping: validated.values, by: \.baseURL).values.map { matches in
			let host = matches[0]
			return ProPresenterHost(
				name: host.name, baseURL: host.baseURL, platform: host.platform,
				osVersion: host.osVersion, hostDescription: host.hostDescription,
				apiVersion: host.apiVersion,
				discoverySources: matches.reduce(into: []) { $0.formUnion($1.discoverySources) }
			)
		}.sorted {
			let order = $0.name.localizedCaseInsensitiveCompare($1.name)
			return order == .orderedSame
				? $0.baseURL.absoluteString < $1.baseURL.absoluteString : order == .orderedAscending
		}
	}
}
