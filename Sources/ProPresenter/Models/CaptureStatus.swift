public struct CaptureStatus: Decodable {
	public enum Status: String, Decodable {
		case inactive
		case active
		case caution
	}

	public var status: Status

	var captureTime: String // 0:00:21

	var statusText: String
}
