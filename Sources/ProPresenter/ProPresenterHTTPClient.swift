internal import Foundation

struct ProPresenterHTTPClient: Sendable {
	var data: @Sendable (URLRequest) async throws -> (Data, URLResponse)
	var bytes: @Sendable (URLRequest) async throws -> (AsyncThrowingStream<UInt8, any Error>, URLResponse)

	static func urlSession(_ urlSession: URLSession) -> Self {
		Self(
			data: { request in
				try await urlSession.data(for: request)
			},
			bytes: { request in
				let (bytes, response) = try await urlSession.bytes(for: request)
				let stream = AsyncThrowingStream<UInt8, any Error> { continuation in
					let task = Task {
						do {
							for try await byte in bytes {
								guard case .terminated = continuation.yield(byte) else { continue }
								return
							}
							continuation.finish()
						} catch {
							continuation.finish(throwing: error)
						}
					}
					continuation.onTermination = { _ in task.cancel() }
				}
				return (stream, response)
			}
		)
	}
}
