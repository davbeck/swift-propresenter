import Foundation
import OSLog

private let logger = Logger(subsystem: "swift-propresenter", category: "client")

public enum Update: Decodable {
	public struct UnrecognizedURLError: Swift.Error {
		var url: String
	}

	case announcementActiveTimeline(Any)
//	case audioPlaylist/{id}Updates(Any)
	case captureStatus(CaptureStatus)
//	case library/{id}(Any)
	case lookCurrent(Any)
	case mediaPlaylists(Any)
//	case mediaPlaylist/{id}Updates(Any)
	case mediaPlaylistActive(Any)
	case mediaPlaylistFocused(Any)
	case messages(Any)
	case activePlaylist(ActivePlaylist)
	case presentationCurrent(Any)
	case presentationSlideIndex(Any)
	case presentationActiveTimeline(Any)
	case presentationFocusedTimeline(Any)
	case stageMessage(Any)
	case statusLayers(Any)
	case statusStageScreens(Any)
	case statusAudienceScreens(Any)
	case statusScreens(Any)
	case statusSlide(Any)
	case timers([Timer])
	case timersCurrent(Any)
	case timerSystemTime(Date)
	case timerVideoCountdown(String)
//	case transport/{layer}Time(Any)
//	case transport/{layer}Current(Any)

	public init(from decoder: Decoder) throws {
		let container = try decoder.container(keyedBy: CodingKeys.self)

		let url = try container.decode(String.self, forKey: .url)

		switch url {
		case "announcement/active/timeline":
			throw UnrecognizedURLError(url: url)
//		case "audio/playlist/{id}/updates":
//			throw UnrecognizedURLError(url: url)
		case "capture/status":
			// {"url":"capture/status","data":{"status":"active","capture_time":"0:00:00","status_text":"Active"}}
			// {"url":"capture/status","data":{"status":"active","capture_time":"0:00:20","status_text":"Active"}}
			// {"url":"capture/status","data":{"status":"inactive","capture_time":"0:00:21","status_text":""}}

			self = try .captureStatus(container.decode(CaptureStatus.self, forKey: .data))
//		case "library/{id}":
//			throw UnrecognizedURLError(url: url)
		case "look/current":
			throw UnrecognizedURLError(url: url)
		case "media/playlists":
			throw UnrecognizedURLError(url: url)
//		case "media/playlist/{id}/updates":
//			throw UnrecognizedURLError(url: url)
		case "media/playlist/active":
			throw UnrecognizedURLError(url: url)
		case "media/playlist/focused":
			throw UnrecognizedURLError(url: url)
		case "messages":
			throw UnrecognizedURLError(url: url)
		case "playlist/active":
			self = try .activePlaylist(container.decode(ActivePlaylist.self, forKey: .data))
		case "presentation/current":
			throw UnrecognizedURLError(url: url)
		case "presentation/slide_index":
			throw UnrecognizedURLError(url: url)
		case "presentation/active/timeline":
			throw UnrecognizedURLError(url: url)
		case "presentation/focused/timeline":
			throw UnrecognizedURLError(url: url)
		case "stage/message":
			throw UnrecognizedURLError(url: url)
		case "status/layers":
			throw UnrecognizedURLError(url: url)
		case "status/stage_screens":
			throw UnrecognizedURLError(url: url)
		case "status/audience_screens":
			throw UnrecognizedURLError(url: url)
		case "status/screens":
			throw UnrecognizedURLError(url: url)
		case "status/slide":
			throw UnrecognizedURLError(url: url)
		case "timers":
			self = try .timers(container.decode([Timer].self, forKey: .data))
		case "timers/current":
			throw UnrecognizedURLError(url: url)
		case "timer/system_time":
			self = try .timerSystemTime(Date(timeIntervalSince1970: container.decode(Double.self, forKey: .data)))
		case "timer/video_countdown":
			self = try .timerVideoCountdown(container.decode(String.self, forKey: .data))
//		case "transport/{layer}/time":
//			throw UnrecognizedURLError(url: url)
//		case "transport/{layer}/current":
//			throw UnrecognizedURLError(url: url)
		default:
			throw UnrecognizedURLError(url: url)
		}
	}

	private enum CodingKeys: String, CodingKey {
		case url
		case data
	}
}

public struct StatusError: Swift.Error {
	public var status: Int
	public var body: String?
}

@MainActor
@Observable
public final class ProPresenterClient {
	public struct InvalidURLError: Swift.Error {
		var baseURL: URL
		var path: String
	}
	
	public nonisolated
	static let defaultPort = 50001
	
	public nonisolated
	static let defaultHost = "localhost"

	public nonisolated
	static let defaultBaseURL = URL(string: "http://localhost:50001")!

	public var baseURL: URL
	let urlSession = URLSession.shared

	let decoder = JSONDecoder()
	let encoder = JSONEncoder()

	public init(baseURL: URL = ProPresenterClient.defaultBaseURL) {
		self.baseURL = baseURL

		decoder.keyDecodingStrategy = .convertFromSnakeCase

		encoder.keyEncodingStrategy = .convertToSnakeCase
	}

	public enum WatchStatus {
		case waiting
		case watching
		case failed(Swift.Error)
	}

	public var watchStatus: WatchStatus = .waiting
	public var timers: [Timer] = []
	public var activePlaylist: ActivePlaylist?
	public var captureStatus: CaptureStatus?

	private func url(for path: String) throws -> URL {
		guard
			let url = URL(string: path, relativeTo: baseURL)
		else { throw InvalidURLError(baseURL: baseURL, path: path) }

		return url
	}

	public func watchUpdates() async {
		do {
			let url = try url(for: "v1/status/updates")
			var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: .infinity)
			request.httpMethod = "POST"
			request.setValue("application/json", forHTTPHeaderField: "Content-Type")
			request.httpBody = try JSONSerialization.data(withJSONObject: [
				"announcement/active/timeline",
//				"audio/playlist/{id}/updates",
				"capture/status",
//				"library/{id}",
				"look/current",
				"media/playlists",
//				"media/playlist/{id}/updates",
				"media/playlist/active",
				"media/playlist/focused",
				"messages",
				"playlist/active",
				"presentation/current",
				"presentation/slide_index",
				"presentation/active/timeline",
				"presentation/focused/timeline",
				"stage/message",
				"status/layers",
				"status/stage_screens",
				"status/audience_screens",
				"status/screens",
				"status/slide",
				"timers",
				"timers/current",
				"timer/system_time",
//				"timer/video_countdown",
//				"transport/{layer}/time",
//				"transport/{layer}/current",
			])

			let (bytes, _) = try await urlSession.bytes(for: request)
			watchStatus = .watching

			var packet = Data()
			for try await byte in bytes {
				packet.append(byte)
				guard packet.suffix(4) == [0x0D, 0x0A, 0x0D, 0x0A] else { continue }

				logger.debug("received packet: \(String(bytes: packet, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "invalid string")")

				do {
					let update = try decoder.decode(Update.self, from: packet)

					switch update {
					case let .timers(timers):
						self.timers = timers
					case let .activePlaylist(playlist):
						activePlaylist = playlist
					case .announcementActiveTimeline:
						break
					case .captureStatus(let status):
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
					case .presentationCurrent:
						break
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
					case .timerSystemTime:
						break
					case .timerVideoCountdown:
						break
					}
				} catch {
					logger.error("failed to parse update: \(error)")
				}

				packet.removeAll(keepingCapacity: true)
			}

			watchStatus = .waiting
		} catch {
			logger.error("watch failed: \(error)")
			watchStatus = .failed(error)
		}

		do {
			try await Task.sleep(for: .seconds(30))
			await watchUpdates()
		} catch {
			// cancelled
		}
	}

	enum Method: String {
		case get
		case put
	}

	private var currentGets: [String: Any] = [:]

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

		let (data, response) = try await urlSession.data(for: request)
		if let response = response as? HTTPURLResponse, response.statusCode >= 300 {
			logger.error("\(method.rawValue) \(path) \(response.statusCode): \(String(bytes: data, encoding: .utf8) ?? data.description)")
			throw StatusError(status: response.statusCode, body: String(bytes: data, encoding: .utf8))
		}

		return data
	}

	// MARK: - Playlists

	func getPlaylists() async throws -> [PlaylistReference] {
		try await fetch(path: "v1/playlists")
	}

	func getPlaylist(_ id: ProPresenterID) async throws -> Playlist {
		try await getPlaylist(id: id.uuid)
	}

	func getPlaylist(id: UUID) async throws -> Playlist {
		try await fetch(path: "v1/playlist/\(id)")
	}

	func triggerPlaylist(playlistID: UUID, itemID: String) async throws {
		_ = try await fetchData(path: "v1/trigger/playlist/\(playlistID)/\(itemID)/0")
	}

	// MARK: - Timers

	func getTimer(_ id: ProPresenterID) async throws -> Timer {
		try await getTimer(id: id.uuid)
	}

	func getTimer(id: UUID) async throws -> Timer {
		try await fetch(path: "v1/timer/\(id)")
	}

	func startTimer(_ id: ProPresenterID) async throws {
		try await startTimer(id: id.uuid)
	}

	func startTimer(id: UUID) async throws {
		_ = try await fetchData(path: "v1/timer/\(id)/start")
	}

	func stopTimer(_ id: ProPresenterID) async throws {
		try await stopTimer(id: id.uuid)
	}

	func stopTimer(id: UUID) async throws {
		_ = try await fetchData(path: "v1/timer/\(id)/stop")
	}

	func resetTimer(_ id: ProPresenterID) async throws {
		try await resetTimer(id: id.uuid)
	}

	func resetTimer(id: UUID) async throws {
		_ = try await fetchData(path: "v1/timer/\(id)/reset")
	}

	func updateTimer(_ timer: Timer) async throws -> Timer {
		let output: Timer = try await fetch(.put, path: "v1/timer/\(timer.id.uuid)", timer)
		return output
	}

	// MARK: - Presentations

	func triggerPresentation(_ id: ProPresenterID) async throws {
		try await triggerPresentation(id: id.uuid)
	}

	func triggerPresentation(id: UUID) async throws {
		_ = try await fetchData(path: "v1/presentation/\(id)/trigger")
	}

	// MARK: - Capture

	func startCaputure() async throws {
		_ = try await fetchData(path: "v1/capture/start")
	}

	func stopCaputure() async throws {
		_ = try await fetchData(path: "v1/capture/stop")
	}
}
