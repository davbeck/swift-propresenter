import Foundation

struct PlaylistReference: Codable, Hashable, Identifiable {
    var id: ProPresenterID

    enum FieldType: String, Codable {
        case playlist
        case group
    }

    var fieldType: FieldType
}
