/// Browses for running ProPresenter instances until cancelled or a handler finishes.
public struct ProPresenterDiscovery: Sendable {
	public enum RunResult<Value: Sendable>: Sendable {
		/// Keep browsing for changes.
		case `continue`

		/// Stop browsing and return the supplied value.
		case finish(Value)
	}

	public init() {}

	/// Delivers a sorted snapshot whenever the validated hosts change, including removals.
	/// The initial snapshot is empty. Cancel the calling task to stop browsing.
	/// Handlers run serially on their own isolation; throwing stops browsing.
	public func run(
		@_inheritActorContext _ handler: @escaping @isolated(any) @Sendable ([ProPresenterHost]) async throws -> Void
	) async throws {
		let _: Never = try await run { hosts in
			try await handler(hosts)
			return RunResult<Never>.continue
		}
	}

	/// Browses until the handler returns `.finish(value)`, then stops all discovery work.
	/// There is no discovery deadline. Apply any timeout to the calling task separately.
	/// Each invocation owns an independent browsing session.
	public func run<Value: Sendable>(
		@_inheritActorContext _ handler: @escaping @isolated(any) @Sendable ([ProPresenterHost]) async throws -> RunResult<Value>
	) async throws -> Value {
		try await DiscoveryCoordinator(
			sources: BonjourCandidateSource.serviceTypes.map { BonjourCandidateSource(serviceType: $0) }
				+ [MulticastCandidateSource(), LocalPreferencesCandidateSource()],
			validator: ProPresenterHostValidator()
		).run(handler)
	}
}

/// All network discovery sources failed. Underlying errors remain available for diagnostics.
public struct ProPresenterDiscoveryError: Swift.Error {
	public struct Failure: Sendable {
		public let source: String
		public let underlyingError: any Swift.Error
	}

	public let failures: [Failure]
}
