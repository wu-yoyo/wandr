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
    func request(_ path: String, method: String = "GET", body: Data? = nil) async throws -> Data {
        guard let root = URL(string: credentials.server), let scheme = root.scheme,
              ["https", "http"].contains(scheme), root.host != nil else {
            throw TravelError.message("Enter a valid server URL, including https:// or http://.")
        }
        var request = URLRequest(url: root.appendingPathComponent(path))
        request.httpMethod = method
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !credentials.token.isEmpty { request.setValue("Bearer \(credentials.token)", forHTTPHeaderField: "Authorization") }
        request.httpBody = body
        let (data, response) = try await URLSession.shared.data(for: request)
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
            state = snapshot; isDemo = true; error = nil; tab = 0
        } catch { self.error = "Couldn’t load your demo progress: \(error.localizedDescription)" }
    }

    private func persistDemo(_ next: TravelState) throws {
        try FileManager.default.createDirectory(at: demoURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder.travel.encode(next).write(to: demoURL, options: .atomic)
        state = next
    }

    func resetDemo() {
        do { try persistDemo(DemoData.make()) } catch { self.error = error.localizedDescription }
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
        credentials = session; state = next; isDemo = false; error = nil; tab = 0
    }

    func signOut() async {
        guard !busy else { return }
        busy = true; defer { busy = false }
        do {
            // Local sign-out must also work offline or after a session expires.
            if !isDemo, let credentials { _ = try? await TravelAPI(credentials: credentials).request("auth/logout", method: "POST") }
            if !isDemo { try CredentialStore.write(nil); credentials = nil }
            state = nil; isDemo = false; error = nil
        } catch { self.error = error.localizedDescription }
    }

    func refresh() async {
        guard !isDemo, let credentials, !loading, !busy else { return }
        loading = true; defer { loading = false }
        do {
            let next = try await TravelAPI(credentials: credentials).sync()
            guard self.credentials?.token == credentials.token, !isDemo else { return }
            state = next; error = nil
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

    func discoverPeople() async throws -> [Traveler] {
        if isDemo { return DemoData.make().people.filter { $0.id != state?.currentUser.id } }
        guard let credentials else { return [] }
        return try JSONDecoder.travel.decode([Traveler].self, from: await TravelAPI(credentials: credentials).request("people"))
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
    func place(_ id: Int) -> Place? { state?.destinations.first { $0.id == id } }
    func visit(_ id: Int) -> TravelVisit? { state?.visits.first { $0.destinationId == id } }
    func traveler(_ id: Int) -> Traveler? { state?.people.first { $0.id == id } }
}
