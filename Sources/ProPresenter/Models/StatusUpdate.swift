public import struct Foundation.Date

public enum Update: Decodable, Equatable {
	public struct UnrecognizedURLError: Swift.Error {
		var url: String
	}

	case announcementActiveTimeline
//	case audioPlaylist/{id}Updates
	case captureStatus(CaptureStatus)
//	case library/{id}
	case lookCurrent
	case mediaPlaylists
//	case mediaPlaylist/{id}Updates
	case mediaPlaylistActive
	case mediaPlaylistFocused
	case messages
	case activePlaylist(ActivePlaylist)
	case presentationCurrent(CurrentPresentation)
	case presentationSlideIndex
	case presentationActiveTimeline
	case presentationFocusedTimeline
	case stageMessage
	case statusLayers
	case statusStageScreens
	case statusAudienceScreens
	case statusScreens
	case statusSlide
	case timers([Timer])
	case timersCurrent
	case timerSystemTime(Date)
	case timerVideoCountdown(String)
//	case transport/{layer}Time
//	case transport/{layer}Current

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
			// received packet: {"url":"playlist/active","data":{"presentation":{"playlist":{"name":"Sample Playlist","index":1,"uuid":"D771FF75-0D51-404C-851A-2EA847D12B72"},"item":{"name":"Way Maker","index":5,"uuid":"D69ADA15-998F-4AEF-9292-A29B240CA43E"},"playlist_item":{"id":{"name":"Way Maker","index":5,"uuid":"D69ADA15-998F-4AEF-9292-A29B240CA43E"},"type":"presentation","is_hidden":false,"is_pco":false,"presentation_info":{"presentation_uuid":"6F889546-A201-4B99-928D-F0D45251162E","arrangement_name":"","arrangement_uuid":""},"destination":"presentation"}},"announcements":{"playlist":null,"item":null,"playlist_item":null}}}
			self = try .activePlaylist(container.decode(ActivePlaylist.self, forKey: .data))
		case "presentation/current":
			self = try .presentationCurrent(container.decode(CurrentPresentation.self, forKey: .data))
		case "presentation/slide_index":
			// received packet: {"url":"presentation/slide_index","data":{"presentation_index":{"index":1,"presentation_id":{"uuid":"6F889546-A201-4B99-928D-F0D45251162E","name":"Way Maker","index":4294967295}}}}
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
