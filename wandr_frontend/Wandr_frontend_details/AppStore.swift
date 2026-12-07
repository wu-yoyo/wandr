import Foundation
import SwiftUI
import Security

struct Credentials: Codable {
    var server: String
    var token: String
}

private enum CredentialStore {
    static let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                      kSecAttrService as String: "edu.cornell.wandr.session",
                                      kSecAttrAccount as String: "current"]
    static func read() -> Credentials? {
        var lookup = query
        lookup[kSecReturnData as String] = true
        lookup[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(lookup as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return try? JSONDecoder().decode(Credentials.self, from: data)
    }
    static func write(_ credentials: Credentials?) throws {
        guard let credentials else { SecItemDelete(query as CFDictionary); return }
        let data = try JSONEncoder().encode(credentials)
        let update = [kSecValueData as String: data]
        let status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var value = query
            value[kSecValueData as String] = data
            value[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            guard SecItemAdd(value as CFDictionary, nil) == errSecSuccess else { throw TravelError.message("Couldn’t securely save your sign-in.") }
        } else if status != errSecSuccess { throw TravelError.message("Couldn’t securely save your sign-in.") }
    }
}

struct TravelAPI {
    var credentials: Credentials
    var session: URLSession = .shared
    func request(_ path: String, method: String = "GET", body: Data? = nil, query: [String: String] = [:]) async throws -> Data {
        var request = URLRequest(url: try APIURL.make(server: credentials.server, path: path, query: query))
        request.httpMethod = method
        request.timeoutInterval = 20
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !credentials.token.isEmpty { request.setValue("Bearer \(credentials.token)", forHTTPHeaderField: "Authorization") }
        request.httpBody = body
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw TravelError.message("The server didn’t respond.") }
        guard (200...299).contains(response.statusCode) else {
            struct Failure: Decodable { var error: String }
            throw TravelError.message((try? JSONDecoder().decode(Failure.self, from: data).error) ?? "The request failed. Please try again.")
        }
        return data
    }
    func sync() async throws -> TravelState { try JSONDecoder.travel.decode(TravelState.self, from: await request("sync")) }
}

@MainActor final class AppStore: ObservableObject {
    @Published private(set) var state: TravelState?
    @Published private(set) var isDemo = false
    @Published private(set) var busy = false
    @Published private(set) var loading = false
    @Published var error: String?
    @Published var tab = 0
    @Published var exploreFollowing = false
    @Published private(set) var unreadCount = 0
    @Published private(set) var sessionID = UUID()
    @Published private(set) var catalogCache: [Int: Place] = [:]
    @Published private(set) var posts: [Int: TravelPost] = [:]
    private var credentials: Credentials?
    var signedIn: Bool { credentials != nil || isDemo }
    var server: String { credentials?.server ?? "http://127.0.0.1:5000" }
    private var demoURL: URL { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Wandr/demo.json") }

    init() { credentials = CredentialStore.read() }

    func start() async {
        if credentials != nil { await refresh() }
    }

    func openDemo() {
        do {
            var snapshot: TravelState
            if FileManager.default.fileExists(atPath: demoURL.path) {
                snapshot = try JSONDecoder.travel.decode(TravelState.self, from: Data(contentsOf: demoURL))
            } else { snapshot = DemoData.make() }
            snapshot.normalizeAllRankings()
            snapshot.updatePatches()
            try persistDemo(snapshot)
            resetSessionCaches()
            state = snapshot; isDemo = true; error = nil; tab = 0
        } catch { self.error = "Couldn’t load your demo progress: \(error.localizedDescription)" }
    }

    private func persistDemo(_ next: TravelState) throws {
        try FileManager.default.createDirectory(at: demoURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder.travel.encode(next).write(to: demoURL, options: .atomic)
        state = next
    }

    func resetDemo() {
        do { try persistDemo(DemoData.make()); resetSessionCaches() } catch { self.error = error.localizedDescription }
    }

    func signIn(server: String, username: String, password: String, name: String, register: Bool) async throws {
        guard !busy else { return }
        busy = true; defer { busy = false }
        struct Auth: Encodable { var username: String; var password: String; var displayName: String }
        struct Result: Decodable { var token: String }
        let api = TravelAPI(credentials: Credentials(server: server.trimmingCharacters(in: .whitespacesAndNewlines), token: ""))
        let data = try await api.request(register ? "auth/register" : "auth/login", method: "POST", body: JSONEncoder.travel.encode(Auth(username: username, password: password, displayName: name)))
        let result = try JSONDecoder().decode(Result.self, from: data)
        let session = Credentials(server: api.credentials.server, token: result.token)
        let next = try await TravelAPI(credentials: session).sync()
        try CredentialStore.write(session)
        resetSessionCaches()
        credentials = session; state = next; isDemo = false; error = nil; tab = 0
        unreadCount = next.unreadNotifications ?? 0
    }

    func signOut() async {
        guard !busy else { return }
        busy = true; defer { busy = false }
        do {
            // Local sign-out must also work offline or after a session expires.
            if !isDemo, let credentials { _ = try? await TravelAPI(credentials: credentials).request("auth/logout", method: "POST") }
            if !isDemo { try CredentialStore.write(nil); credentials = nil }
            resetSessionCaches()
            state = nil; isDemo = false; error = nil
        } catch { self.error = error.localizedDescription }
    }

    func refresh() async {
        guard !isDemo, let credentials, !loading, !busy else { return }
        loading = true; defer { loading = false }
        do {
            let next = try await TravelAPI(credentials: credentials).sync()
            guard self.credentials?.token == credentials.token, !isDemo else { return }
            state = next; unreadCount = next.unreadNotifications ?? 0; error = nil
        } catch {
            guard self.credentials?.token == credentials.token, !isDemo else { return }
            self.error = error.localizedDescription
        }
    }

    private func mutate(_ path: String, method: String, body: Data? = nil) async throws {
        guard let credentials else { throw TravelError.message("Please sign in.") }
        let api = TravelAPI(credentials: credentials)
        _ = try await api.request(path, method: method, body: body)
        do { state = try await api.sync() }
        catch { throw TravelError.message("Your change was saved, but refreshing failed. Pull down to refresh before making another change.") }
    }

    func saveVisit(_ draft: VisitSubmission, place: Place) async throws {
        guard !busy, !loading, var next = state else { throw TravelError.message("Please wait for your current change to finish.") }
        busy = true; defer { busy = false }
        if isDemo {
            try next.save(draft, place: place)
            try persistDemo(next)
        } else { try await mutate("visits/\(place.id)", method: "PUT", body: JSONEncoder.travel.encode(draft)) }
    }

    func deleteVisit(_ place: Place) async throws {
        guard !busy, !loading, var next = state else { throw TravelError.message("Please wait for your current change to finish.") }
        busy = true; defer { busy = false }
        if isDemo { next.removeVisit(place); try persistDemo(next) }
        else { try await mutate("visits/\(place.id)", method: "DELETE") }
    }

    func toggleWishlist(_ place: Place) async {
        guard !busy, !loading, var next = state else { return }
        busy = true; defer { busy = false }
        do {
            let saved = next.wishlist.contains(place.id)
            if isDemo {
                if saved { next.wishlist.removeAll { $0 == place.id } }
                else if !next.visits.contains(where: { $0.destinationId == place.id }) { next.wishlist.append(place.id) }
                try persistDemo(next)
            } else { try await mutate("wishlist/\(place.id)", method: saved ? "DELETE" : "PUT") }
        } catch { self.error = error.localizedDescription }
    }

    func discoverPeople(query: String = "") async throws -> [Traveler] {
        if isDemo { return DemoData.make().people.filter { $0.id != state?.currentUser.id && (query.isEmpty || "\($0.name) \($0.username)".localizedCaseInsensitiveContains(query)) } }
        return try await fetch("people", query: ["q": query])
    }

    func toggleFollow(_ traveler: Traveler) async {
        guard !busy, !loading, var next = state else { return }
        busy = true; defer { busy = false }
        do {
            let follows = next.following.contains(traveler.id)
            if isDemo {
                if follows { next.following.removeAll { $0 == traveler.id } }
                else { next.following.append(traveler.id) }
                try persistDemo(next)
            } else { try await mutate("following/\(traveler.id)", method: follows ? "DELETE" : "PUT") }
        } catch { self.error = error.localizedDescription }
    }

    var visibleActivity: [TravelVisit] {
        guard let state else { return [] }
        return state.activity.filter { state.following.contains($0.userId) && ["public", "friends"].contains($0.audience) }
    }
    func place(_ id: Int) -> Place? { state?.destinations.first { $0.id == id } ?? catalogCache[id] }
    func visit(_ id: Int) -> TravelVisit? { state?.visits.first { $0.destinationId == id } }
    func traveler(_ id: Int) -> Traveler? { state?.people.first { $0.id == id } }
}

extension AppStore {
    private func resetSessionCaches() {
        sessionID = UUID(); catalogCache = [:]; posts = [:]; unreadCount = 0
    }

    func fetch<T: Decodable>(_ path: String, query: [String: String] = [:], method: String = "GET", body: Data? = nil) async throws -> T {
        let session = sessionID
        guard !isDemo, let credentials else { throw TravelError.message("Sign in to connect with other travelers.") }
        let data = try await TravelAPI(credentials: credentials).request(path, method: method, body: body, query: query)
        try Task.checkCancellation()
        guard session == sessionID else { throw CancellationError() }
        return try JSONDecoder.travel.decode(T.self, from: data)
    }

    private func cache(_ places: [Place]) {
        for place in places { catalogCache[place.id] = place }
    }
    private func cache(_ values: [TravelPost]) {
        for post in values {
            posts[post.id] = post
            if let place = post.visit.destination { catalogCache[place.id] = place }
        }
    }

    func destination(_ id: Int) async throws -> Place {
        if let cached = place(id) { return cached }
        let value: Place = try await fetch("destinations/\(id)")
        cache([value]); return value
    }

    func destinations(query: String, category: String, area: DiscoveryArea?, page: Int = 1, following: Bool = false, patchID: Int? = nil) async throws -> CatalogPage {
        if isDemo {
            let friendIDs = Set(visibleActivity.map(\.destinationId))
            let values = (state?.destinations ?? []).filter {
                (query.isEmpty || "\($0.name) \($0.country) \($0.kind)".localizedCaseInsensitiveContains(query)) &&
                (category.isEmpty || $0.category == category) && (!following || friendIDs.contains($0.id)) && (area == nil || area!.contains($0))
            }
            return CatalogPage(destinations: values, page: 1, total: values.count, hasMore: false)
        }
        var params = ["q": query, "category": category, "page": String(page), "per_page": "40", "sort": "prominence", "map": "true", "zoom": String(area?.zoom ?? 2)]
        if let area { params["bbox"] = area.bbox }
        if following { params["following"] = "true" }
        let path = patchID.map { "patches/\($0)/destinations" } ?? (following ? "following/destinations" : "destinations")
        let value: CatalogPage = try await fetch(path, query: params)
        cache(value.destinations); return value
    }

    private func demoPosts() -> [TravelPost] {
        guard let state else { return [] }
        let social = state.demoSocial ?? DemoSocial()
        return (state.activity + state.visits).filter {
            $0.audience == "public" || ($0.audience == "friends" && (state.following.contains($0.userId) || $0.userId == state.currentUser.id))
        }.compactMap { visit in
            guard let author = state.people.first(where: { $0.id == visit.userId }) ?? (visit.userId == state.currentUser.id ? state.currentUser : nil), let place = place(visit.destinationId) else { return nil }
            // IDs are stable even if fixture visit IDs overlap between travelers.
            let id = visit.userId * 1_000_000 + visit.id
            var authorState = state
            if visit.userId != state.currentUser.id {
                authorState.currentUser = author
                authorState.visits = state.activity.filter { $0.userId == author.id }
            }
            var rated = visit; rated.destination = place; rated.score = authorState.score(for: visit); rated.postId = id
            return TravelPost(id: id, author: author, visit: rated, createdAt: visit.visitedAt ?? "", updatedAt: visit.visitedAt ?? "", likeCount: social.likedPosts.contains(id) ? 1 : 0, commentCount: social.comments.filter { $0.postId == id }.count, shareCount: 0, liked: social.likedPosts.contains(id))
        }.sorted { $0.updatedAt > $1.updatedAt }
    }

    func feed(scope: String = "all", reviews: Bool = false, page: Int = 1, personID: Int? = nil) async throws -> PostPage {
        let value: PostPage
        if isDemo {
            let values = demoPosts().filter {
                (personID == nil || $0.author.id == personID) && (scope != "following" || state?.following.contains($0.author.id) == true) && (!reviews || !($0.visit.notes ?? "").isEmpty)
            }
            value = PostPage(posts: values, total: values.count, page: 1, hasMore: false)
        } else {
            value = try await fetch(personID.map { "people/\($0)/posts" } ?? "feed", query: ["scope": scope, "reviews": reviews ? "true" : "false", "page": String(page)])
        }
        cache(value.posts); return value
    }

    func post(_ id: Int) async throws -> TravelPost {
        let value: TravelPost
        if isDemo {
            guard let found = demoPosts().first(where: { $0.id == id }) else { throw TravelError.message("This post is no longer shared.") }
            value = found
        } else { value = try await fetch("posts/\(id)") }
        cache([value]); return value
    }

    func like(_ post: TravelPost) async throws {
        if isDemo, var next = state {
            var social = next.demoSocial ?? DemoSocial()
            if post.liked { social.likedPosts.removeAll { $0 == post.id } } else if !social.likedPosts.contains(post.id) { social.likedPosts.append(post.id) }
            next.demoSocial = social; try persistDemo(next)
            _ = try await self.post(post.id)
        } else {
            let value: TravelPost = try await fetch("posts/\(post.id)/like", method: post.liked ? "DELETE" : "PUT")
            cache([value])
        }
    }

    func comments(_ id: Int, page: Int = 1) async throws -> CommentPage {
        if isDemo { return CommentPage(comments: state?.demoSocial?.comments.filter { $0.postId == id } ?? [], page: 1, hasMore: false) }
        return try await fetch("posts/\(id)/comments", query: ["page": String(page)])
    }
    func addComment(_ text: String, to id: Int) async throws {
        if isDemo, var next = state {
            var social = next.demoSocial ?? DemoSocial()
            social.comments.append(PostComment(id: (social.comments.map(\.id).max() ?? 0) + 1, author: next.currentUser, text: text, createdAt: ISO8601DateFormatter().string(from: Date()), postId: id))
            next.demoSocial = social; try persistDemo(next)
        } else {
            let _: PostComment = try await fetch("posts/\(id)/comments", method: "POST", body: JSONEncoder().encode(["text": text]))
        }
        _ = try await post(id)
    }
    func deleteComment(_ comment: PostComment, from id: Int) async throws {
        let session = sessionID
        if isDemo, var next = state {
            next.demoSocial?.comments.removeAll { $0.id == comment.id }; try persistDemo(next)
        } else {
            guard let credentials else { return }
            _ = try await TravelAPI(credentials: credentials).request("posts/\(id)/comments/\(comment.id)", method: "DELETE")
        }
        guard session == sessionID else { throw CancellationError() }
        _ = try await post(id)
    }
    func share(_ id: Int, with person: Traveler) async throws {
        struct Result: Decodable { var shared: Bool }
        let _: Result = try await fetch("posts/\(id)/shares", method: "POST", body: JSONEncoder().encode(["recipient_id": person.id]))
        _ = try await post(id)
    }
    func shareURL(_ id: Int) -> URL? { try? APIURL.make(server: server, path: "", query: ["post": String(id)]) }

    func notifications(page: Int = 1) async throws -> NotificationPage {
        if isDemo { return NotificationPage(notifications: [], unreadCount: 0, page: 1, hasMore: false, latestId: 0) }
        let value: NotificationPage = try await fetch("notifications", query: ["page": String(page)])
        unreadCount = value.unreadCount; return value
    }
    func pollNotifications() async {
        guard signedIn, !isDemo, state != nil else { return }
        _ = try? await notifications()
    }
    func markRead(through id: Int) async throws {
        guard !isDemo else { return }
        struct Result: Decodable { var unreadCount: Int }
        let value: Result = try await fetch("notifications/read", method: "PUT", body: JSONEncoder().encode(["through_id": id]))
        unreadCount = value.unreadCount
    }
    func patchDetail(_ patch: TravelPatch) async throws -> TravelPatch {
        if isDemo { return state?.patches.first { $0.id == patch.id } ?? patch }
        let value: TravelPatch = try await fetch("patches/\(patch.id)")
        cache(value.destinations ?? []); return value
    }
}
