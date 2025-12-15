public struct CaptureStatus: Decodable, Equatable {
	public enum Status: String, Decodable, Equatable {
		case inactive
		case active
		case caution
	}

	public var status: Status

	var captureTime: String // 0:00:21

	var statusText: String
}
