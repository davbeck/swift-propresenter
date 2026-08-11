public import struct Foundation.Date
public import struct Foundation.URL
public import class Foundation.URLSession
import OSLog

private let logger = Logger(subsystem: "swift-propresenter", category: "client")

public struct StatusError: Swift.Error, Equatable, Sendable {
	public var status: Int
	public var body: String?

	public init(status: Int, body: String? = nil) {
		self.status = status
		self.body = body
	}
}

public struct InvalidHTTPResponseError: Swift.Error, Equatable, Sendable {
	public init() {}
}

public struct InvalidAPIVersionError: Swift.Error, Equatable, Sendable {
	public var apiVersion: String

	public init(apiVersion: String) {
		self.apiVersion = apiVersion
	}
}

@MainActor
@Observable
public final class ProPresenterClient {
	public struct InvalidURLError: Swift.Error {
		var baseURL: URL
		var path: String
	}

	public nonisolated static let defaultPort = 50001

	public nonisolated static let defaultHost = "localhost"

	public nonisolated static let defaultBaseURL = URL(string: "http://localhost:50001")!

	public var baseURL: URL {
		didSet {
			guard baseURL != oldValue else { return }

			endpointGeneration &+= 1
			cachedAPIVersion = nil
			apiVersion = nil
			activeStreamTask?.cancel()
			activeSleepTask?.cancel()
			clearObservedState()
		}
	}

	let httpClient: ProPresenterHTTPClient
	let sleep: @Sendable (Duration) async throws -> Void

	let decoder = JSONDecoder()
	let encoder = JSONEncoder()

	public convenience init(baseURL: URL = ProPresenterClient.defaultBaseURL) {
		let configuration = URLSessionConfiguration.default
		self.init(baseURL: baseURL, httpClient: .urlSession(URLSession(configuration: configuration)))
	}

	public convenience init(baseURL: URL = ProPresenterClient.defaultBaseURL, urlSession: URLSession) {
		self.init(baseURL: baseURL, httpClient: .urlSession(urlSession))
	}

	init(
		baseURL: URL,
		httpClient: ProPresenterHTTPClient,
		sleep: @escaping @Sendable (Duration) async throws -> Void = { duration in
			try await ContinuousClock().sleep(for: duration)
		}
	) {
		self.baseURL = baseURL
		self.httpClient = httpClient
		self.sleep = sleep

		decoder.keyDecodingStrategy = .convertFromSnakeCase

		encoder.keyEncodingStrategy = .convertToSnakeCase
		encoder.outputFormatting = .withoutEscapingSlashes
	}

	public enum WatchStatus {
		case waiting
		case watching
		case failed(Swift.Error)
	}

	public enum StatusSubscription: String, CaseIterable, Sendable {
		case captureStatus = "capture/status"
		case activePlaylist = "playlist/active"
		case currentPresentation = "presentation/current"
		case timers
		case systemTime = "timer/system_time"
	}

	public var watchStatus: WatchStatus = .waiting
	public var timers: [Timer] = []
	public var activePlaylist: ActivePlaylist?
	public var presentationCurrent: CurrentPresentation?
	public var captureStatus: CaptureStatus?
	public var systemTime: Date?
	public private(set) var apiVersion: String?

	private struct Version: Decodable {
		var apiVersion: String
	}

	private enum WatchAttemptResult {
		case cancelled
		case disconnected(receivedUpdate: Bool)
		case failed
	}

	private var watchGeneration = 0
	private var endpointGeneration = 0
	private var streamGeneration = 0
	private var sleepGeneration = 0
	private var activeStreamTask: Task<WatchAttemptResult, Never>?
	private var activeSleepTask: Task<Bool, Never>?
	private var cachedAPIVersion: (baseURL: URL, version: String)?

	private func url(for path: String, relativeTo baseURL: URL? = nil) throws -> URL {
		let baseURL = baseURL ?? self.baseURL
		guard
			let url = URL(string: path, relativeTo: baseURL)
		else { throw InvalidURLError(baseURL: baseURL, path: path) }

		return url
	}

	public func watchUpdates(
		subscriptions: [StatusSubscription] = StatusSubscription.allCases,
		retryDelay: Duration = .seconds(1),
		maximumRetryDelay: Duration = .seconds(30)
	) async {
		watchGeneration &+= 1
		let watchGeneration = watchGeneration
		activeStreamTask?.cancel()
		activeSleepTask?.cancel()

		let initialRetryDelay = max(retryDelay, .zero)
		let maximumRetryDelay = max(maximumRetryDelay, initialRetryDelay)
		var nextRetryDelay = initialRetryDelay

		while !Task.isCancelled, watchGeneration == self.watchGeneration {
			let baseURL = baseURL
			let endpointGeneration = endpointGeneration
			streamGeneration &+= 1
			let streamGeneration = streamGeneration
			let streamTask = Task { @MainActor [weak self] in
				guard let self else { return WatchAttemptResult.cancelled }
				return await watchUpdatesUntilDisconnected(
					baseURL: baseURL,
					endpointGeneration: endpointGeneration,
					watchGeneration: watchGeneration,
					subscriptions: subscriptions
				)
			}
			activeStreamTask = streamTask

			let result = await withTaskCancellationHandler {
				await streamTask.value
			} onCancel: {
				streamTask.cancel()
			}
			if streamGeneration == self.streamGeneration {
				activeStreamTask = nil
			}

			guard !Task.isCancelled, watchGeneration == self.watchGeneration else { return }
			guard endpointGeneration == self.endpointGeneration else {
				nextRetryDelay = initialRetryDelay
				continue
			}

			let shouldResetBackoff: Bool
			switch result {
			case .cancelled:
				return
			case let .disconnected(receivedUpdate):
				watchStatus = .waiting
				shouldResetBackoff = receivedUpdate
			case .failed:
				shouldResetBackoff = false
			}

			if shouldResetBackoff {
				nextRetryDelay = initialRetryDelay
			}

			sleepGeneration &+= 1
			let sleepGeneration = sleepGeneration
			let sleep = sleep
			let retryDelay = nextRetryDelay
			let sleepTask = Task {
				do {
					try await sleep(retryDelay)
					return true
				} catch {
					return false
				}
			}
			activeSleepTask = sleepTask
			let didSleep = await withTaskCancellationHandler {
				await sleepTask.value
			} onCancel: {
				sleepTask.cancel()
			}
			if sleepGeneration == self.sleepGeneration {
				activeSleepTask = nil
			}

			guard !Task.isCancelled, watchGeneration == self.watchGeneration else { return }
			guard endpointGeneration == self.endpointGeneration else {
				nextRetryDelay = initialRetryDelay
				continue
			}
			guard didSleep else { return }

			if !shouldResetBackoff {
				nextRetryDelay = min(nextRetryDelay + nextRetryDelay, maximumRetryDelay)
			}
		}
	}

	private func watchUpdatesUntilDisconnected(
		baseURL: URL,
		endpointGeneration: Int,
		watchGeneration: Int,
		subscriptions: [StatusSubscription]
	) async -> WatchAttemptResult {
		do {
			guard isCurrent(endpointGeneration: endpointGeneration, watchGeneration: watchGeneration) else {
				return .cancelled
			}
			watchStatus = .waiting

			let apiVersion = try await resolveAPIVersion(
				relativeTo: baseURL,
				endpointGeneration: endpointGeneration,
				useCache: false
			)
			try Task.checkCancellation()
			guard isCurrent(endpointGeneration: endpointGeneration, watchGeneration: watchGeneration) else {
				return .cancelled
			}

			let url = try url(for: "\(apiVersion)/status/updates", relativeTo: baseURL)
			var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: .infinity)
			request.httpMethod = "POST"
			request.setValue("application/json", forHTTPHeaderField: "Content-Type")
			request.httpBody = try encoder.encode(subscriptions.map(\.rawValue))

			let (bytes, response) = try await httpClient.bytes(request)
			try validate(response)
			try Task.checkCancellation()
			guard isCurrent(endpointGeneration: endpointGeneration, watchGeneration: watchGeneration) else {
				return .cancelled
			}
			watchStatus = .watching

			var packet = Data()
			var receivedUpdate = false
			for try await byte in bytes {
				try Task.checkCancellation()
				guard isCurrent(endpointGeneration: endpointGeneration, watchGeneration: watchGeneration) else {
					return .cancelled
				}

				packet.append(byte)
				let delimiterLength: Int
				if packet.suffix(4) == [0x0D, 0x0A, 0x0D, 0x0A] {
					delimiterLength = 4
				} else if packet.suffix(2) == [0x0A, 0x0A] {
					delimiterLength = 2
				} else {
					continue
				}

				let updateData = Data(packet.dropLast(delimiterLength))
				packet.removeAll(keepingCapacity: true)
				guard !updateData.isEmpty else { continue }

				do {
					let update = try decoder.decode(Update.self, from: updateData)
					apply(update)
					receivedUpdate = true
				} catch {
					logger.debug("received packet: \(String(bytes: updateData, encoding: .utf8) ?? "invalid string")")
					logger.error("failed to parse update: \(error)")
				}
			}

			guard isCurrent(endpointGeneration: endpointGeneration, watchGeneration: watchGeneration) else {
				return .cancelled
			}
			clearObservedState(for: subscriptions)
			watchStatus = .waiting
			return .disconnected(receivedUpdate: receivedUpdate)
		} catch {
			guard isCurrent(endpointGeneration: endpointGeneration, watchGeneration: watchGeneration) else {
				return .cancelled
			}
			clearObservedState(for: subscriptions)
			guard !Task.isCancelled else {
				watchStatus = .waiting
				return .cancelled
			}
			logger.error("watch failed: \(error)")
			watchStatus = .failed(error)
			return .failed
		}
	}

	private func isCurrent(endpointGeneration: Int, watchGeneration: Int) -> Bool {
		endpointGeneration == self.endpointGeneration && watchGeneration == self.watchGeneration
	}

	private func resolveAPIVersion(
		relativeTo baseURL: URL,
		endpointGeneration: Int,
		useCache: Bool = true
	) async throws -> String {
		if useCache, let cachedAPIVersion, cachedAPIVersion.baseURL == baseURL {
			return cachedAPIVersion.version
		}

		let url = try url(for: "version", relativeTo: baseURL)
		let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData)
		let (data, response) = try await httpClient.data(request)
		try validate(response, body: data)
		let versionResponse = try decoder.decode(Version.self, from: data)
		let apiVersion = versionResponse.apiVersion.trimmingCharacters(in: .whitespacesAndNewlines)
		let numericVersion = apiVersion.dropFirst()
		guard
			apiVersion.first == "v",
			!numericVersion.isEmpty,
			numericVersion.utf8.allSatisfy({ (0x30 ... 0x39).contains($0) })
		else { throw InvalidAPIVersionError(apiVersion: versionResponse.apiVersion) }

		try Task.checkCancellation()
		guard endpointGeneration == self.endpointGeneration, baseURL == self.baseURL else {
			throw CancellationError()
		}
		cachedAPIVersion = (baseURL, apiVersion)
		self.apiVersion = apiVersion
		return apiVersion
	}

	private func validate(_ response: URLResponse, body: Data? = nil) throws {
		guard let response = response as? HTTPURLResponse else {
			throw InvalidHTTPResponseError()
		}
		guard (200 ..< 300).contains(response.statusCode) else {
			throw StatusError(
				status: response.statusCode,
				body: body.flatMap { String(bytes: $0, encoding: .utf8) }
			)
		}
	}

	private func clearObservedState() {
		watchStatus = .waiting
		clearObservedState(for: StatusSubscription.allCases)
	}

	private func clearObservedState(for subscriptions: [StatusSubscription]) {
		for subscription in subscriptions {
			switch subscription {
			case .captureStatus:
				if captureStatus != nil {
					captureStatus = nil
				}
			case .activePlaylist:
				if activePlaylist != nil {
					activePlaylist = nil
				}
			case .currentPresentation:
				if presentationCurrent != nil {
					presentationCurrent = nil
				}
			case .timers:
				if !timers.isEmpty {
					timers = []
				}
			case .systemTime:
				if systemTime != nil {
					systemTime = nil
				}
			}
		}
	}

	private func apply(_ update: Update) {
		switch update {
		case let .timers(timers):
			self.timers = timers
		case let .activePlaylist(playlist):
			activePlaylist = playlist
		case .announcementActiveTimeline:
			break
		case let .captureStatus(status):
			captureStatus = status
		case .lookCurrent:
			break
		case .mediaPlaylists:
			break
		case .mediaPlaylistActive:
			break
		case .mediaPlaylistFocused:
			break
		case .messages:
			break
		case let .presentationCurrent(current):
			presentationCurrent = current
		case .presentationSlideIndex:
			break
		case .presentationActiveTimeline:
			break
		case .presentationFocusedTimeline:
			break
		case .stageMessage:
			break
		case .statusLayers:
			break
		case .statusStageScreens:
			break
		case .statusAudienceScreens:
			break
		case .statusScreens:
			break
		case .statusSlide:
			break
		case .timersCurrent:
			break
		case let .timerSystemTime(systemTime):
			self.systemTime = systemTime
		case .timerVideoCountdown:
			break
		}
	}

	enum Method: String {
		case get
		case put
	}

	func fetch<Output: Decodable>(_ method: Method, path: String, _ input: some Encodable) async throws -> Output {
		let inputData = try encoder.encode(input)
		return try await fetch(method, path: path, body: inputData)
	}

	func fetch<Output: Decodable>(_ method: Method = .get, path: String, body: Data? = nil) async throws -> Output {
		let data = try await fetchData(method, path: path, body: body)

		do {
			return try decoder.decode(Output.self, from: data)
		} catch {
			logger.error("\(method.rawValue) \(path) \(error): \(String(bytes: data, encoding: .utf8) ?? data.description)")
			throw error
		}
	}

	func fetchData(_ method: Method = .get, path: String, body: Data? = nil) async throws -> Data {
		let url = try url(for: path)
		var request = URLRequest(url: url)
		request.httpMethod = method.rawValue.uppercased()

		if let body {
			request.httpBody = body
			request.setValue("application/json", forHTTPHeaderField: "content-type")
		}

		let (data, response) = try await httpClient.data(request)
		do {
			try validate(response, body: data)
		} catch {
			let status = (response as? HTTPURLResponse)?.statusCode.description ?? "invalid response"
			logger.error("\(method.rawValue) \(path) \(status): \(String(bytes: data, encoding: .utf8) ?? data.description)")
			throw error
		}

		return data
	}

	private func versionedPath(_ path: String) async throws -> String {
		let baseURL = baseURL
		let endpointGeneration = endpointGeneration
		let apiVersion = try await resolveAPIVersion(relativeTo: baseURL, endpointGeneration: endpointGeneration)
		try Task.checkCancellation()
		guard endpointGeneration == self.endpointGeneration, baseURL == self.baseURL else {
			throw CancellationError()
		}
		return "\(apiVersion)/\(path)"
	}

	private func fetchVersioned<Output: Decodable>(
		_ method: Method = .get,
		path: String,
		body: Data? = nil
	) async throws -> Output {
		try await fetch(method, path: versionedPath(path), body: body)
	}

	private func fetchVersioned<Output: Decodable>(
		_ method: Method,
		path: String,
		_ input: some Encodable
	) async throws -> Output {
		let inputData = try encoder.encode(input)
		return try await fetchVersioned(method, path: path, body: inputData)
	}

	private func fetchVersionedData(_ method: Method = .get, path: String, body: Data? = nil) async throws -> Data {
		try await fetchData(method, path: versionedPath(path), body: body)
	}

	// MARK: - Playlists

	func getPlaylists() async throws -> [PlaylistReference] {
		try await fetchVersioned(path: "playlists")
	}

	func getPlaylist(_ id: ProPresenterID) async throws -> Playlist {
		try await getPlaylist(id: id.uuid)
	}

	func getPlaylist(id: UUID) async throws -> Playlist {
		try await fetchVersioned(path: "playlist/\(id)")
	}

	func triggerPlaylist(playlistID: UUID, itemID: String) async throws {
		_ = try await fetchVersionedData(path: "trigger/playlist/\(playlistID)/\(itemID)/0")
	}

	// MARK: - Timers

	func getTimer(_ id: ProPresenterID) async throws -> Timer {
		try await getTimer(id: id.uuid)
	}

	func getTimer(id: UUID) async throws -> Timer {
		try await fetchVersioned(path: "timer/\(id)")
	}

	func startTimer(_ id: ProPresenterID) async throws {
		try await startTimer(id: id.uuid)
	}

	func startTimer(id: UUID) async throws {
		_ = try await fetchVersionedData(path: "timer/\(id)/start")
	}

	func stopTimer(_ id: ProPresenterID) async throws {
		try await stopTimer(id: id.uuid)
	}

	func stopTimer(id: UUID) async throws {
		_ = try await fetchVersionedData(path: "timer/\(id)/stop")
	}

	func resetTimer(_ id: ProPresenterID) async throws {
		try await resetTimer(id: id.uuid)
	}

	func resetTimer(id: UUID) async throws {
		_ = try await fetchVersionedData(path: "timer/\(id)/reset")
	}

	func updateTimer(_ timer: Timer) async throws -> Timer {
		let output: Timer = try await fetchVersioned(.put, path: "timer/\(timer.id.uuid)", timer)
		return output
	}

	// MARK: - Presentations

	func triggerPresentation(_ id: ProPresenterID) async throws {
		try await triggerPresentation(id: id.uuid)
	}

	func triggerPresentation(id: UUID) async throws {
		_ = try await fetchVersionedData(path: "presentation/\(id)/trigger")
	}

	// MARK: - Capture

	func startCaputure() async throws {
		_ = try await fetchVersionedData(path: "capture/start")
	}

	func stopCaputure() async throws {
		_ = try await fetchVersionedData(path: "capture/stop")
	}
}
