public struct CaptureStatus: Equatable {
	public enum Status: String, Decodable, Equatable {
		case inactive
		case active
		case caution
	}

	public var status: Status

	public var captureTime: String // 0:00:21

	public var statusText: String

	public init(status: Status, captureTime: String, statusText: String) {
		self.status = status
		self.captureTime = captureTime
		self.statusText = statusText
	}
}

extension CaptureStatus: Decodable {}
