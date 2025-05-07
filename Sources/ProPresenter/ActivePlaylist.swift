import Foundation

public struct ActivePlaylist: Codable, Hashable {
	public struct Layer: Codable, Hashable {
		public var playlist: ProPresenterID?
		public var item: ProPresenterID?

		public init(from decoder: Decoder) throws {
			let container = try decoder.container(keyedBy: CodingKeys.self)

			playlist = try? container.decode(ProPresenterID.self, forKey: .playlist)
			item = try? container.decode(ProPresenterID.self, forKey: .item)
		}
	}

	public var presentation: Layer?
	public var announcements: Layer?
}
