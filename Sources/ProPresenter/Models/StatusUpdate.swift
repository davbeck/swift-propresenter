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
			// received packet: {"url":"presentation/current","data":{"presentation":{"id":{"uuid":"6F889546-A201-4B99-928D-F0D45251162E","name":"Way Maker","index":4294967295},"groups":[{"name":"Blank","color":{"red":0.0,"green":0.0,"blue":0.0,"alpha":1.0},"slides":[{"enabled":true,"notes":"","text":"","label":"ProContent_WinterGrove.mp4","size":{"width":1920,"height":1080}}],"uuid":"BB71A2C9-85F4-4BA9-8288-9FF5EA433993"},{"name":"Verse 1","color":{"red":0.0,"green":0.46666666865348816,"blue":0.800000011920929,"alpha":1.0},"slides":[{"enabled":true,"notes":"","text":"You are here\nmoving in our midst","label":"","size":{"width":1920,"height":1080}},{"enabled":true,"notes":"","text":"I worship You\nI worship You","label":"","size":{"width":1920,"height":1080}},{"enabled":true,"notes":"","text":"You are here\nworking in this place","label":"","size":{"width":1920,"height":1080}},{"enabled":true,"notes":"","text":"I worship You\nI worship You","label":"","size":{"width":1920,"height":1080}}],"uuid":"C31C8756-A732-46F7-982C-038A8F6590BF"},{"name":"Chorus 1","color":{"red":0.800000011920929,"green":0.0,"blue":0.30588236451148987,"alpha":1.0},"slides":[{"enabled":true,"notes":"","text":"(You are) Way Maker Miracle Worker Promise Keeper","label":"","size":{"width":1920,"height":1080}},{"enabled":true,"notes":"","text":"Light in the darkness \nmy God that is who You are","label":"","size":{"width":1920,"height":1080}}],"uuid":"7905065E-4223-4BE6-88CE-F9489EF908F4"},{"name":"Verse 2","color":{"red":0.0,"green":0.3490196168422699,"blue":0.6000000238418579,"alpha":1.0},"slides":[{"enabled":true,"notes":"","text":"You are here\ntouching ev'ry heart","label":"","size":{"width":1920,"height":1080}},{"enabled":true,"notes":"","text":"I worship You\nI worship You","label":"","size":{"width":1920,"height":1080}},{"enabled":true,"notes":"","text":"You are here\nhealing ev'ry heart","label":"","size":{"width":1920,"height":1080}},{"enabled":true,"notes":"","text":"I worship You\nI worship You","label":"","size":{"width":1920,"height":1080}}],"uuid":"46803B7C-505D-448B-87F1-6ED0F13390A0"},{"name":"Verse 3","color":{"red":0.0,"green":0.23529411852359772,"blue":0.4000000059604645,"alpha":1.0},"slides":[{"enabled":true,"notes":"","text":"You are here\nturning lives around","label":"","size":{"width":1920,"height":1080}},{"enabled":true,"notes":"","text":"I worship You\nI worship You","label":"","size":{"width":1920,"height":1080}},{"enabled":true,"notes":"","text":"You are here\nmending ev'ry heart","label":"","size":{"width":1920,"height":1080}},{"enabled":true,"notes":"","text":"I worship You yeah\nI worship You Lord","label":"","size":{"width":1920,"height":1080}}],"uuid":"77EE3BBE-97A7-45CC-BC03-D3C6D31CD121"},{"name":"Tag","color":{"red":0.800000011920929,"green":0.16078431904315948,"blue":0.16078431904315948,"alpha":1.0},"slides":[{"enabled":true,"notes":"","text":"That is who You are\nThat is who You are","label":"","size":{"width":1920,"height":1080}},{"enabled":true,"notes":"","text":"That is who You are\nThat is who You are","label":"","size":{"width":1920,"height":1080}}],"uuid":"542A19C3-2FD5-4EF0-8200-3F63A7793113"},{"name":"Bridge","color":{"red":0.4627451002597809,"green":0.0,"blue":0.800000011920929,"alpha":1.0},"slides":[{"enabled":true,"notes":"","text":"Even when I don't see it\nYou're working","label":"","size":{"width":1920,"height":1080}},{"enabled":true,"notes":"","text":"Even when I don't feel it\nYou're working","label":"","size":{"width":1920,"height":1080}},{"enabled":true,"notes":"","text":"You never stop\nYou never stop working","label":"","size":{"width":1920,"height":1080}},{"enabled":true,"notes":"","text":"You never stop\nYou never stop working","label":"","size":{"width":1920,"height":1080}}],"uuid":"92D1B1C9-331C-4AC0-8E1E-BA8B5509A825"}],"has_timeline":false,"presentation_path":"/Users/davbeck/Library/Application Support/RenewedVision/ProPresenter/UserWorkspaces/ProPresenter/Libraries/Sample 1/Way Maker.pro","destination":"presentation","arrangements":[],"current_arrangement":"","field_type":"standard","is_authorized":true}}}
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
