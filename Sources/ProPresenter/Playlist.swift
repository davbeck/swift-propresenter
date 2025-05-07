import Foundation

struct Playlist: Codable, Hashable, Identifiable {
    var id: ProPresenterID

    struct Item: Codable, Hashable, Identifiable {
        var id: ProPresenterID

        enum Kind: String, Codable {
            case presentation
            case placeholder
            case header
            case media
            case audio
            case livevideo
        }

        var type: Kind
        var isHidden: Bool
        var isPCO: Bool

        //		var headerColor:

        enum CodingKeys: String, CodingKey {
            case id
            case type
            case isHidden
            case isPCO = "isPco"
        }
    }

    var items: [Item]
}
