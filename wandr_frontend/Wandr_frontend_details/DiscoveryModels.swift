import Foundation

struct PatchRequirements: Codable {
    var members: [String]?
    var regions: [String]?
    var subtypes: [String]?
    var categories: [String]?
    var countries: [String]?
}
struct PatchCountry: Codable, Identifiable {
    var code: String
    var name: String
    var id: String { code }
}

/// Query values are encoded separately from paths (names can contain &, +, or accents).
enum APIURL {
    static func make(server: String, path: String, query: [String: String] = [:]) throws -> URL {
        guard let root = URL(string: server), ["http", "https"].contains(root.scheme ?? ""), root.host != nil,
              var components = URLComponents(url: root.appendingPathComponent(path), resolvingAgainstBaseURL: false) else {
            throw TravelError.message("Enter a valid server URL, including https:// or http://.")
        }
        components.queryItems = query.isEmpty ? nil : query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let url = components.url else { throw TravelError.message("Couldn’t create the request URL.") }
        return url
    }
}

struct CatalogPage: Decodable {
    var destinations: [Place]
    var page: Int
    var total: Int
    var hasMore: Bool
    var map: CatalogMap?
}
struct CatalogMap: Decodable {
    var features: [MapFeature]
    var total: Int
    var bounds: [Double]?
}
struct MapFeature: Decodable, Identifiable {
    var type: String
    var id: String
    var destinationID: Int?
    var name: String?
    var latitude: Double
    var longitude: Double
    var count: Int
    var bounds: [Double]?
    enum CodingKeys: String, CodingKey { case type, id, name, latitude, longitude, count, bounds }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        type = try c.decode(String.self, forKey: .type)
        if type == "destination" {
            let value = try c.decode(Int.self, forKey: .id)
            destinationID = value; id = "place-\(value)"
        } else { id = "cluster-" + (try c.decode(String.self, forKey: .id)) }
        name = try c.decodeIfPresent(String.self, forKey: .name)
        latitude = try c.decode(Double.self, forKey: .latitude)
        longitude = try c.decode(Double.self, forKey: .longitude)
        count = try c.decode(Int.self, forKey: .count)
        bounds = try c.decodeIfPresent([Double].self, forKey: .bounds)
    }
}

struct DiscoveryArea: Equatable {
    var latitude: Double
    var longitude: Double
    var latitudeDelta: Double
    var longitudeDelta: Double
    static let ithaca = Self(latitude: 42.444, longitude: -76.495, latitudeDelta: 0.12, longitudeDelta: 0.12)
    static let world = Self(latitude: 0, longitude: 0, latitudeDelta: 180, longitudeDelta: 360)
    static func wrap(_ longitude: Double) -> Double { (longitude + 180).truncatingRemainder(dividingBy: 360) + (longitude < -180 ? 180 : -180) }
    var bbox: String {
        let west = longitudeDelta >= 360 ? -180 : Self.wrap(longitude - longitudeDelta / 2)
        let east = longitudeDelta >= 360 ? 180 : Self.wrap(longitude + longitudeDelta / 2)
        return [west, max(-90, latitude - latitudeDelta / 2), east, min(90, latitude + latitudeDelta / 2)].map { String($0) }.joined(separator: ",")
    }
    var zoom: Int { min(20, max(0, Int(log2(360 / max(0.00001, longitudeDelta))) + 1)) }
    func contains(_ place: Place) -> Bool {
        let values = bbox.split(separator: ",").compactMap { Double($0) }
        return place.latitude >= values[1] && place.latitude <= values[3] &&
            (values[0] <= values[2] ? (values[0]...values[2]).contains(place.longitude) : place.longitude >= values[0] || place.longitude <= values[2])
    }
}

struct TravelPost: Codable, Identifiable {
    var id: Int
    var author: Traveler
    var visit: TravelVisit
    var createdAt: String
    var updatedAt: String
    var likeCount: Int
    var commentCount: Int
    var shareCount: Int
    var liked: Bool
}
struct PostPage: Decodable {
    var posts: [TravelPost]
    var total: Int
    var page: Int
    var hasMore: Bool
}
struct PostComment: Codable, Identifiable {
    var id: Int
    var author: Traveler
    var text: String
    var createdAt: String
    var postId: Int? = nil
}
struct CommentPage: Decodable {
    var comments: [PostComment]
    var page: Int
    var hasMore: Bool
}
struct TravelNotification: Codable, Identifiable {
    var id: Int
    var kind: String
    var actor: Traveler
    var postId: Int
    var destination: String
    var read: Bool
    var createdAt: String
    var message: String {
        let action = kind == "like" ? "liked your visit to" : kind == "comment" ? "commented on" : kind == "share" ? "shared a visit to" : "ranked"
        return "\(actor.name) \(action) \(destination)"
    }
}
struct NotificationPage: Decodable {
    var notifications: [TravelNotification]
    var unreadCount: Int
    var page: Int
    var hasMore: Bool
    var latestId: Int
}
struct DemoSocial: Codable {
    var likedPosts: [Int] = []
    var comments: [PostComment] = []
}
struct PostRoute: Identifiable { var id: Int }
