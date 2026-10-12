import Foundation
import Network
import Testing

@testable import ProPresenter

@Suite(.timeLimit(.minutes(1)))
struct DiscoveryBrowsingTests {
	@Test @MainActor func updatesSourcesRemovesHostsAndFinishes() async throws {
		let source = ControlledSource()
		let bonjour = candidate(.bonjour)
		let multicast = candidate(.multicast)
		var stage = 0
		let result: String = try await DiscoveryCoordinator(sources: [source], validator: TestValidator()).run { hosts in
			switch stage {
			case 0:
				#expect(hosts.isEmpty)
				stage = 1
				source.continuation.yield([bonjour])
			case 1:
				#expect(hosts.count == 1)
				#expect(hosts[0].discoverySources == [.bonjour])
				stage = 2
				source.continuation.yield([bonjour, multicast])
			case 2:
				#expect(hosts.count == 1)
				#expect(hosts[0].discoverySources == [.bonjour, .multicast])
				stage = 3
				source.continuation.yield([multicast])
			case 3:
				#expect(hosts[0].discoverySources == [.multicast])
				stage = 4
				source.continuation.yield([])
			default:
				#expect(hosts.isEmpty)
				return .finish("done")
			}
			return .continue
		}
		#expect(result == "done")
		#expect(await source.lifecycle.stopped)
	}

	@Test func cancellationStopsSources() async throws {
		let source = ControlledSource()
		let task = Task {
			try await DiscoveryCoordinator(sources: [source], validator: TestValidator()).run { _ in
				ProPresenterDiscovery.RunResult<Void>.continue
			}
		}
		await source.lifecycle.waitUntilStarted()
		task.cancel()
		await #expect(throws: CancellationError.self) { try await task.value }
		#expect(await source.lifecycle.stopped)
	}

	@Test func handlerErrorStopsSources() async throws {
		let source = ControlledSource()
		await #expect(throws: TestFailure.self) {
			let _: Void = try await DiscoveryCoordinator(sources: [source], validator: TestValidator()).run { _ in
				await source.lifecycle.waitUntilStarted()
				throw TestFailure.example
			}
		}
		#expect(await source.lifecycle.stopped)
	}

	@Test func failuresRetainUnderlyingErrors() async throws {
		let source = ControlledSource()
		source.continuation.finish(throwing: TestFailure.example)
		do {
			let _: Void = try await DiscoveryCoordinator(sources: [source], validator: TestValidator()).run { _ in .continue }
			Issue.record("Expected source failure")
		} catch let error as ProPresenterDiscoveryError {
			#expect(error.failures.count == 1)
			#expect(error.failures.first?.underlyingError is TestFailure)
		}
	}

	@Test func oneFailedSourceDoesNotStopBrowsing() async throws {
		let failed = ControlledSource()
		failed.continuation.finish(throwing: TestFailure.example)
		let healthy = ControlledSource()
		healthy.continuation.yield([candidate(.bonjour)])
		let host: ProPresenterHost = try await DiscoveryCoordinator(sources: [failed, healthy], validator: TestValidator()).run { hosts in
			guard let host = hosts.first else { return .continue }
			return .finish(host)
		}
		#expect(host.name == "Friday")
	}

	@Test @MainActor func revalidatesWithoutNewAdvertisements() async throws {
		let source = ControlledSource()
		let validator = MutableValidator()
		source.continuation.yield([candidate(.bonjour)])
		var appeared = false
		let _: Void = try await DiscoveryCoordinator(
			sources: [source], validator: validator, refreshInterval: .milliseconds(10)
		).run { hosts in
			if !hosts.isEmpty {
				appeared = true
				await validator.setAvailable(false)
			} else if appeared {
				return .finish(())
			}
			return .continue
		}
		#expect(appeared)
	}

	@Test func browsesBeyondTheFormerLifetimeCandidateLimit() async throws {
		let source = ControlledSource()
		let candidates = Set((1 ... 300).map {
			DiscoveryCandidate(endpoint: .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: UInt16($0))!), source: .bonjour)
		})
		let validator = CountingValidator()
		source.continuation.yield(candidates)
		let count: Int = try await DiscoveryCoordinator(sources: [source], validator: validator).run { hosts in
			guard hosts.count == 300 else { return .continue }
			return .finish(hosts.count)
		}
		#expect(count == 300)
		#expect(await validator.maximumActive <= 16)
		#expect(await validator.calls == 300)
	}

	@Test @MainActor func ignoresValidationFromARemovedAdvertisement() async throws {
		let source = ControlledSource()
		let old = candidate(.bonjour)
		let marker = candidate(.multicast)
		let gate = SourceLifecycle()
		let validator = DelayedValidator(gate: gate)
		let driver = Task {
			await gate.waitUntilStarted()
			source.continuation.yield([marker])
		}
		source.continuation.yield([old])
		let names: [String] = try await DiscoveryCoordinator(sources: [source], validator: validator).run { hosts in
			let names = hosts.map(\.name)
			#expect(!names.contains("Old"))
			if names.count == 2 {
				return .finish(names)
			}
			if names == ["Friday"] {
				source.continuation.yield([old, marker])
				await gate.stop()
			}
			return .continue
		}
		await driver.value
		#expect(names == ["Friday", "New"])
	}

	private func candidate(_ source: ProPresenterHost.DiscoverySource) -> DiscoveryCandidate {
		DiscoveryCandidate(endpoint: .hostPort(host: "127.0.0.1", port: 50_001), source: source)
	}
}

private enum TestFailure: Error { case example }

private struct ControlledSource: DiscoveryCandidateSource {
	let name = "test"
	let isNetworkSource = true
	let stream: AsyncThrowingStream<Set<DiscoveryCandidate>, any Error>
	let continuation: AsyncThrowingStream<Set<DiscoveryCandidate>, any Error>.Continuation
	let lifecycle = SourceLifecycle()

	init() {
		(stream, continuation) = AsyncThrowingStream.makeStream()
	}

	func run(_ update: @escaping @Sendable (Set<DiscoveryCandidate>) -> Void) async throws {
		await lifecycle.start()
		do {
			for try await candidates in stream { update(candidates) }
		} catch {
			await lifecycle.stop()
			throw error
		}
		await lifecycle.stop()
	}
}

private actor SourceLifecycle {
	var started = false
	var stopped = false
	var waiters: [CheckedContinuation<Void, Never>] = []
	var stopWaiters: [CheckedContinuation<Void, Never>] = []
	func start() {
		started = true
		for waiter in waiters { waiter.resume() }
		waiters.removeAll()
	}
	func stop() {
		stopped = true
		for waiter in stopWaiters { waiter.resume() }
		stopWaiters.removeAll()
	}
	func waitUntilStopped() async {
		if stopped { return }
		await withCheckedContinuation { stopWaiters.append($0) }
	}
	func waitUntilStarted() async {
		if started { return }
		await withCheckedContinuation { waiters.append($0) }
	}
}

private struct TestValidator: DiscoveryCandidateValidating {
	func validate(_ candidate: DiscoveryCandidate) async throws -> ProPresenterHost? {
		ProPresenterHost(
			name: "Friday", baseURL: DiscoveryEndpoint(networkEndpoint: candidate.endpoint)!.baseURL!,
			platform: "mac", osVersion: "26", hostDescription: "ProPresenter 21.4", apiVersion: "v1",
			discoverySources: [candidate.source]
		)
	}
}

private actor MutableValidator: DiscoveryCandidateValidating {
	var available = true
	func setAvailable(_ value: Bool) { available = value }
	func validate(_ candidate: DiscoveryCandidate) async throws -> ProPresenterHost? {
		if !available { return nil }
		return try await TestValidator().validate(candidate)
	}
}

private actor CountingValidator: DiscoveryCandidateValidating {
	var active = 0
	var maximumActive = 0
	var calls = 0
	func validate(_ candidate: DiscoveryCandidate) async throws -> ProPresenterHost? {
		active += 1
		calls += 1
		maximumActive = max(maximumActive, active)
		defer { active -= 1 }
		await Task.yield()
		return try await TestValidator().validate(candidate)
	}
}

private actor DelayedValidator: DiscoveryCandidateValidating {
	let gate: SourceLifecycle
	var calls = 0
	init(gate: SourceLifecycle) { self.gate = gate }
	func validate(_ candidate: DiscoveryCandidate) async throws -> ProPresenterHost? {
		if candidate.source == .multicast { return try await TestValidator().validate(candidate) }
		calls += 1
		let name = calls == 1 ? "Old" : "New"
		if calls == 1 {
			await gate.start()
			await gate.waitUntilStopped()
		}
		return ProPresenterHost(
			name: name, baseURL: URL(string: "http://127.0.0.1:50002")!,
			platform: "mac", osVersion: "26", hostDescription: "ProPresenter", apiVersion: "v1",
			discoverySources: [candidate.source]
		)
	}
}
