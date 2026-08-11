import CustomDump
import Foundation
import Testing

@testable import ProPresenter

@MainActor
struct ProPresenterClientTests {
	@Test func probesVersionAndClearsPlaylistItemAfterEOF() async throws {
		let recorder = RequestRecorder()
		let itemID = UUID(uuidString: "D69ADA15-998F-4AEF-9292-A29B240CA43E")!
		let packet = Data(
			"""
			{"url":"playlist/active","data":{"presentation":{"playlist":{"name":"Sunday","index":1,"uuid":"D771FF75-0D51-404C-851A-2EA847D12B72"},"item":{"name":"Way Maker","index":5,"uuid":"\(itemID.uuidString)"}},"announcements":null}}\r\n\r\n
			""".utf8
		)
		let httpClient = ProPresenterHTTPClient(
			data: { request in
				await recorder.record(.data, request: request)
				return (
					Data(#"{"api_version":"v42"}"#.utf8),
					response(for: request, status: 200)
				)
			},
			bytes: { request in
				await recorder.record(.stream, request: request)
				return (byteStream(packet), response(for: request, status: 200))
			}
		)
		let client = ProPresenterClient(
			baseURL: URL(string: "http://friday.local:50001")!,
			httpClient: httpClient,
			sleep: { _ in throw CancellationError() }
		)

		await client.watchUpdates(subscriptions: [.activePlaylist])

		expectNoDifference(client.apiVersion, "v42")
		expectNoDifference(client.activePlaylist, nil)
		let requests = await recorder.requests()
		expectNoDifference(
			requests,
			[
				.init(kind: .data, url: "http://friday.local:50001/version", method: "GET", body: nil),
				.init(
					kind: .stream,
					url: "http://friday.local:50001/v42/status/updates",
					method: "POST",
					body: Data(#"["playlist/active"]"#.utf8)
				),
			]
		)
	}

	@Test func playlistUpdatePreservesItemIdentity() throws {
		let itemID = UUID(uuidString: "D69ADA15-998F-4AEF-9292-A29B240CA43E")!
		let update = try decodeUpdate(playlistPacket(name: "Way Maker", uuid: itemID.uuidString))
		guard case let .activePlaylist(playlist) = update else {
			Issue.record("Expected an active playlist update")
			return
		}

		expectNoDifference(playlist.presentation?.item?.uuid, itemID)
		expectNoDifference(playlist.presentation?.item?.name, "Way Maker")
	}

	@Test func clearsEverySubscribedPropertyAfterEOF() async throws {
		let httpClient = ProPresenterHTTPClient(
			data: { request in
				(
					Data(#"{"api_version":"v1"}"#.utf8),
					response(for: request, status: 200)
				)
			},
			bytes: { request in
				(byteStream(Data()), response(for: request, status: 200))
			}
		)
		let client = ProPresenterClient(
			baseURL: URL(string: "http://friday.local:50001")!,
			httpClient: httpClient,
			sleep: { _ in throw CancellationError() }
		)
		guard case let .activePlaylist(activePlaylist) = try decodeUpdate(
			playlistPacket(name: "Current", uuid: "BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB")
		) else {
			Issue.record("Expected an active playlist update")
			return
		}
		client.activePlaylist = activePlaylist
		client.captureStatus = .init(status: .active, captureTime: "0:00:01", statusText: "Active")
		client.presentationCurrent = .init(
			presentation: .init(
				id: .init(
					name: "Presentation",
					index: 0,
					uuid: UUID(uuidString: "CCCCCCCC-CCCC-CCCC-CCCC-CCCCCCCCCCCC")!
				)
			)
		)
		client.timers = [
			.init(
				id: .init(
					name: "Timer",
					index: 0,
					uuid: UUID(uuidString: "DDDDDDDD-DDDD-DDDD-DDDD-DDDDDDDDDDDD")!
				),
				allowsOverrun: false,
				countdown: nil,
				countDownToTime: nil
			),
		]
		client.systemTime = Date(timeIntervalSince1970: 1_000)

		await client.watchUpdates()

		expectNoDifference(client.activePlaylist, nil)
		expectNoDifference(client.captureStatus, nil)
		expectNoDifference(client.presentationCurrent, nil)
		expectNoDifference(client.timers, [])
		expectNoDifference(client.systemTime, nil)
	}

	@Test func validatesStreamResponseAndUsesBoundedExponentialBackoff() async throws {
		let recorder = RequestRecorder()
		let sleeps = SleepRecorder(stopAfter: 4)
		let httpClient = ProPresenterHTTPClient(
			data: { request in
				await recorder.record(.data, request: request)
				return (
					Data(#"{"api_version":"v1"}"#.utf8),
					response(for: request, status: 200)
				)
			},
			bytes: { request in
				await recorder.record(.stream, request: request)
				return (byteStream(Data()), response(for: request, status: 503))
			}
		)
		let client = ProPresenterClient(
			baseURL: URL(string: "http://friday.local:50001")!,
			httpClient: httpClient,
			sleep: { duration in try await sleeps.sleep(for: duration) }
		)
		guard case let .activePlaylist(activePlaylist) = try decodeUpdate(
			playlistPacket(name: "Stale", uuid: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA")
		) else {
			Issue.record("Expected an active playlist update")
			return
		}
		client.activePlaylist = activePlaylist

		await client.watchUpdates(retryDelay: .seconds(1), maximumRetryDelay: .seconds(4))

		let durations = await sleeps.durations()
		let dataRequestCount = await recorder.dataRequestCount()
		let streamRequestCount = await recorder.streamRequestCount()
		let firstStreamBody = await recorder.firstStreamBody()
		expectNoDifference(durations, [.seconds(1), .seconds(2), .seconds(4), .seconds(4)])
		expectNoDifference(dataRequestCount, 4)
		expectNoDifference(streamRequestCount, 4)
		expectNoDifference(client.activePlaylist, nil)
		expectNoDifference(
			firstStreamBody,
			Data(#"["capture/status","playlist/active","presentation/current","timers","timer/system_time"]"#.utf8)
		)
		guard case let .failed(error) = client.watchStatus else {
			Issue.record("Expected the client to retain the most recent stream failure")
			return
		}
		expectNoDifference(error as? StatusError, StatusError(status: 503))
	}

	@Test(.timeLimit(.minutes(1)))
	func cancellingWatcherClearsSubscribedState() async throws {
		let streams = ControlledStreams()
		let httpClient = await streams.httpClient()
		let client = ProPresenterClient(
			baseURL: URL(string: "http://friday.local:50001")!,
			httpClient: httpClient,
			sleep: { _ in throw CancellationError() }
		)
		guard case let .activePlaylist(activePlaylist) = try decodeUpdate(
			playlistPacket(name: "Stale", uuid: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA")
		) else {
			Issue.record("Expected an active playlist update")
			return
		}
		client.activePlaylist = activePlaylist
		let watchTask = Task {
			await client.watchUpdates(subscriptions: [.activePlaylist])
		}

		_ = await streams.request(at: 0)
		watchTask.cancel()
		await watchTask.value

		expectNoDifference(client.activePlaylist, nil)
		guard case .waiting = client.watchStatus else {
			Issue.record("Expected a cancelled watcher to return to waiting")
			return
		}
	}

	@Test(.timeLimit(.minutes(1)))
	func changingEndpointCancelsTheOldStreamAndReconnectsImmediately() async throws {
		let streams = ControlledStreams()
		let httpClient = await streams.httpClient()
		let client = ProPresenterClient(
			baseURL: URL(string: "http://old.local:50001")!,
			httpClient: httpClient,
			sleep: { _ in throw CancellationError() }
		)
		let watchTask = Task {
			await client.watchUpdates(subscriptions: [.activePlaylist])
		}

		let firstRequest = await streams.request(at: 0)
		expectNoDifference(firstRequest.url?.host(), "old.local")

		guard case let .activePlaylist(activePlaylist) = try decodeUpdate(
			playlistPacket(name: "Old", uuid: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA")
		) else {
			Issue.record("Expected an active playlist update")
			return
		}
		client.activePlaylist = activePlaylist
		client.baseURL = URL(string: "http://new.local:50001")!
		expectNoDifference(client.activePlaylist, nil)
		let secondRequest = await streams.request(at: 1)
		expectNoDifference(secondRequest.url?.host(), "new.local")

		await streams.send(playlistPacket(name: "Stale", uuid: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA"), to: 0)
		await streams.finish(0)
		await streams.send(playlistPacket(name: "Current", uuid: "BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB"), to: 1)
		await streams.finish(1)
		await watchTask.value

		expectNoDifference(client.activePlaylist, nil)
		expectNoDifference(client.apiVersion, "v1")
	}
}

private actor RequestRecorder {
	enum Kind: Equatable, Sendable {
		case data
		case stream
	}

	struct Request: Equatable, Sendable {
		var kind: Kind
		var url: String
		var method: String
		var body: Data?
	}

	private var recordedRequests: [Request] = []

	func record(_ kind: Kind, request: URLRequest) {
		recordedRequests.append(
			.init(
				kind: kind,
				url: request.url?.absoluteString ?? "",
				method: request.httpMethod ?? "GET",
				body: request.httpBody
			)
		)
	}

	func requests() -> [Request] {
		recordedRequests
	}

	func streamRequestCount() -> Int {
		recordedRequests.count(where: { $0.kind == .stream })
	}

	func dataRequestCount() -> Int {
		recordedRequests.count(where: { $0.kind == .data })
	}

	func firstStreamBody() -> Data? {
		recordedRequests.first(where: { $0.kind == .stream })?.body
	}
}

private actor SleepRecorder {
	private let stopAfter: Int
	private var recordedDurations: [Duration] = []

	init(stopAfter: Int) {
		self.stopAfter = stopAfter
	}

	func sleep(for duration: Duration) throws {
		recordedDurations.append(duration)
		if recordedDurations.count == stopAfter {
			throw CancellationError()
		}
	}

	func durations() -> [Duration] {
		recordedDurations
	}
}

private actor ControlledStreams {
	private struct Waiter {
		var index: Int
		var continuation: CheckedContinuation<URLRequest, Never>
	}

	private var requests: [URLRequest] = []
	private var continuations: [AsyncThrowingStream<UInt8, any Error>.Continuation] = []
	private var waiters: [Waiter] = []

	func httpClient() -> ProPresenterHTTPClient {
		ProPresenterHTTPClient(
			data: { request in
				(
					Data(#"{"api_version":"v1"}"#.utf8),
					response(for: request, status: 200)
				)
			},
			bytes: { [self] request in
				await register(request)
			}
		)
	}

	func request(at index: Int) async -> URLRequest {
		if requests.indices.contains(index) {
			return requests[index]
		}
		return await withCheckedContinuation { continuation in
			waiters.append(.init(index: index, continuation: continuation))
		}
	}

	func send(_ data: Data, to index: Int) {
		for byte in data {
			continuations[index].yield(byte)
		}
	}

	func finish(_ index: Int) {
		continuations[index].finish()
	}

	private func register(_ request: URLRequest) -> (AsyncThrowingStream<UInt8, any Error>, URLResponse) {
		let (stream, continuation) = AsyncThrowingStream<UInt8, any Error>.makeStream()
		requests.append(request)
		continuations.append(continuation)

		for waiterIndex in waiters.indices.reversed() where requests.indices.contains(waiters[waiterIndex].index) {
			let waiter = waiters.remove(at: waiterIndex)
			waiter.continuation.resume(returning: requests[waiter.index])
		}

		return (stream, response(for: request, status: 200))
	}
}

private func byteStream(_ data: Data) -> AsyncThrowingStream<UInt8, any Error> {
	AsyncThrowingStream { continuation in
		for byte in data {
			continuation.yield(byte)
		}
		continuation.finish()
	}
}

private func response(for request: URLRequest, status: Int) -> HTTPURLResponse {
	HTTPURLResponse(
		url: request.url!,
		statusCode: status,
		httpVersion: "HTTP/1.1",
		headerFields: ["Content-Type": "application/json"]
	)!
}

private func playlistPacket(name: String, uuid: String) -> Data {
	Data(
		"""
		{"url":"playlist/active","data":{"presentation":{"playlist":null,"item":{"name":"\(name)","index":0,"uuid":"\(uuid)"}},"announcements":null}}\r\n\r\n
		""".utf8
	)
}

private func decodeUpdate(_ data: Data) throws -> Update {
	let decoder = JSONDecoder()
	decoder.keyDecodingStrategy = .convertFromSnakeCase
	return try decoder.decode(Update.self, from: data)
}
