import Foundation

@main struct NativeAPITests {
    static func main() throws {
        guard CommandLine.arguments.count == 2 else { fatalError("Pass the exported fixture directory") }
        let directory = URL(fileURLWithPath: CommandLine.arguments[1])
        func decode<T: Decodable>(_ name: String, as type: T.Type) throws -> T {
            try JSONDecoder.travel.decode(type, from: Data(contentsOf: directory.appendingPathComponent(name + ".json")))
        }
        let snapshot = try decode("sync", as: TravelState.self)
        precondition(!snapshot.visits.isEmpty && snapshot.patches.count == 100)
        precondition(snapshot.visits.allSatisfy { $0.rankPosition != nil && $0.postId != nil && $0.destination != nil })
        let restored = try JSONDecoder.travel.decode(TravelState.self, from: JSONEncoder.travel.encode(snapshot))
        precondition(restored.visits == snapshot.visits)
        let world = try decode("world", as: CatalogPage.self)
        precondition(world.total > 10000 && world.destinations.count == 40 && world.hasMore)
        precondition(world.map!.features.reduce(0) { $0 + $1.count } == world.total, "Clusters must represent the entire catalog, not just the list page")
        precondition(world.map!.features.contains { $0.type == "cluster" && $0.destinationID == nil })
        let local = try decode("ithaca", as: CatalogPage.self)
        precondition(local.map!.features.contains { $0.destinationID != nil && $0.count == 1 })
        let crossing = try decode("dateline", as: CatalogPage.self)
        precondition(crossing.destinations.allSatisfy { $0.longitude >= 170 || $0.longitude <= -170 })
        let search = try decode("search", as: CatalogPage.self)
        precondition(search.total > 0 && search.destinations.allSatisfy { $0.category == "city" })
        let feed = try decode("feed", as: PostPage.self)
        precondition(!feed.posts.isEmpty && feed.posts.allSatisfy { $0.visit.destination != nil && $0.visit.score != nil })
        let post = try decode("post", as: TravelPost.self)
        precondition(post.liked && post.likeCount == 1 && post.commentCount == 1)
        let comments = try decode("comments", as: CommentPage.self)
        precondition(comments.comments.first?.text == "A native app comment 🌍")
        let inbox = try decode("notifications", as: NotificationPage.self)
        precondition(inbox.unreadCount > 0 && inbox.latestId > 0 && inbox.notifications.first?.kind == "share")
        let patch = try decode("destination_patch", as: TravelPatch.self)
        precondition(patch.destinations?.isEmpty == false && patch.destinations?.allSatisfy { $0.catalogKey != nil } == true)
        let countries = try decode("country_patch", as: TravelPatch.self)
        precondition(countries.countries?.isEmpty == false && countries.requirements?.members?.isEmpty == false)
        let secret = try decode("secret_patch", as: TravelPatch.self)
        precondition(secret.locked == true && secret.requirements == nil && secret.destinations == nil && secret.emblem == "questionmark")

        let query = ["q": "São Paulo & parks + museums", "bbox": "170,-90,-170,90", "page": "2"]
        let url = try APIURL.make(server: "https://example.com/api/", path: "destinations", query: query)
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        precondition(url.path == "/api/destinations")
        precondition(Dictionary(uniqueKeysWithValues: components.queryItems!.map { ($0.name, $0.value!) }) == query)
        let area = DiscoveryArea(latitude: 0, longitude: 180, latitudeDelta: 180, longitudeDelta: 20)
        let bounds = area.bbox.split(separator: ",").compactMap { Double($0) }
        precondition(bounds == [170, -90, -170, 90])
        precondition(DiscoveryArea.world.bbox == "-180.0,-90.0,180.0,90.0")
        for longitude in stride(from: -720.0, through: 720, by: 0.5) { precondition((-180...180).contains(DiscoveryArea.wrap(longitude))) }
        var demo = DemoData.make()
        precondition(demo.demoSocial == nil, "Old local demos remain decodable without new fields")
        demo.demoSocial = DemoSocial(likedPosts: [42], comments: [PostComment(id: 1, author: demo.currentUser, text: "Saved locally", createdAt: "2026-01-01", postId: 42)])
        let savedDemo = try JSONDecoder.travel.decode(TravelState.self, from: JSONEncoder.travel.encode(demo))
        precondition(savedDemo.demoSocial?.likedPosts == [42] && savedDemo.demoSocial?.comments.first?.postId == 42)
        print("Passed native API contracts: worldwide clusters, dateline, search, feed, interactions, inbox, collection checklists, secret redaction, query encoding, and demo persistence")
    }
}
