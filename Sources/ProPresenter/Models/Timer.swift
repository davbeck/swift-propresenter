public import struct Foundation.TimeInterval

enum TimerAction: CaseIterable {
	case start
	case stop
	case reset
}

public struct Timer: Codable, Hashable {
	public var id: ProPresenterID
	public var allowsOverrun: Bool

	public struct Countdown: Codable, Hashable {
		public var duration: TimeInterval
	}

	public var countdown: Countdown?

	public struct CountDownToTime: Codable, Hashable {
		public enum Period: String, Codable, Hashable {
			case am
			case pm
			case is24Hour = "is_24_hour"
		}

		public var timeOfDay: TimeInterval
		public var period: Period
	}

	public var countDownToTime: CountDownToTime?

	public struct Elapsed: Codable, Hashable {
		public var startTime: TimeInterval
	}
}

extension Timer: Identifiable {}
