public import struct Foundation.UUID

public struct Presentation: Codable, Hashable, Identifiable {
	public var id: ProPresenterID
//	public var groups: [Group]
//	public var hasTimeline: Bool
//	public var presentationPath: String
//	public var destination: Destination
//	public var arrangements: [String]
//	public var currentArrangement: String
//	public var fieldType: String
//	public var isAuthorized: Bool

	private enum CodingKeys: String, CodingKey {
		case id
//		case groups
//		case hasTimeline = "has_timeline"
//		case presentationPath = "presentation_path"
//		case destination
//		case arrangements
//		case currentArrangement = "current_arrangement"
//		case fieldType = "field_type"
//		case isAuthorized = "is_authorized"
	}

	public enum Destination: String, Codable {
		case presentation
		case announcements
	}

	public struct Group: Codable, Hashable {
		public var name: String
		public var color: Color
		public var slides: [Slide]
		public var uuid: UUID
	}

	public struct Slide: Codable, Hashable {
		public var enabled: Bool
		public var notes: String
		public var text: String
		public var label: String
		public var size: Size

		public struct Size: Codable, Hashable {
			public var width: Int
			public var height: Int
		}
	}

	public struct Color: Codable, Hashable {
		public var red: Double
		public var green: Double
		public var blue: Double
		public var alpha: Double
	}
}
