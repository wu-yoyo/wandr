import SwiftUI

struct FeedView: View {
    @EnvironmentObject var store: AppStore
    @State private var scope = "all"
    @State private var reviewsOnly = false
    @State private var settings = false
    @State private var people = false
    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                ScreenHeading(eyebrow: "Better with your people", title: "Activity") { settings = true }.padding(.horizontal, 20)
                Picker("Audience", selection: $scope) { Text("Everyone").tag("all"); Text("Following").tag("following") }.pickerStyle(.segmented).padding(.horizontal, 20)
                HStack {
                    Toggle("Reviews only", isOn: $reviewsOnly).fixedSize()
                    Spacer()
                    Button { people = true } label: { Label("Find people", systemImage: "person.badge.plus") }
                }.font(.caption).padding(.horizontal, 20)
                PostListView(scope: scope, reviewsOnly: reviewsOnly)
            }.wandrCanvas().toolbar(.hidden, for: .navigationBar)
                .sheet(isPresented: $settings) { SettingsView() }
                .sheet(isPresented: $people) { PeopleView() }
        }
    }
}

struct PostListView: View {
    @EnvironmentObject var store: AppStore
    var scope = "all"
    var reviewsOnly = false
    var personID: Int? = nil
    @State private var ids: [Int] = []
    @State private var page = 0
    @State private var hasMore = false
    @State private var loading = false
    @State private var error: String?
    @State private var generation = UUID()
    @State private var selected: PostRoute?
    private var key: String { "\(scope)|\(reviewsOnly)|\(personID ?? 0)|\(store.state?.following ?? [])|\(store.state?.visits ?? [])" }
    var body: some View {
        ScrollView {
            LazyVStack(spacing: 16) {
                if store.isDemo { Text("Offline sample. Likes and comments stay on this device.").font(.caption).foregroundStyle(WandrStyle.muted) }
                if personID == nil {
                    Button { store.exploreFollowing = true; store.tab = 0 } label: {
                        Label("Explore places from people you follow", systemImage: "map").font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity).padding(14).background(WandrStyle.green.opacity(0.07), in: RoundedRectangle(cornerRadius: 14))
                    }
                }
                if let error { Text(error).font(.subheadline).foregroundStyle(.red); Button("Try again") { Task { await load() } } }
                ForEach(ids, id: \.self) { id in
                    if let post = store.posts[id] { PostCard(post: post) { selected = PostRoute(id: id) } }
                }
                if loading { ProgressView("Loading visits…") }
                if !loading && ids.isEmpty && error == nil { Text("No shared visits yet. Find travelers to follow, or share your first rated visit.").foregroundStyle(WandrStyle.muted).padding(.vertical, 30) }
                if hasMore { Button("Load more visits") { Task { await load(more: true) } }.buttonStyle(SecondaryButton()).disabled(loading) }
            }.padding(20)
        }.refreshable { await store.refresh(); await load() }
            .task(id: key) { await load() }
            .sheet(item: $selected, onDismiss: { Task { await load() } }) { PostDetailView(postID: $0.id) }
    }
    private func load(more: Bool = false) async {
        if more && loading { return }
        let request = UUID(); generation = request; let requestKey = key
        loading = true; error = nil
        if !more { ids = [] }
        defer { if generation == request { loading = false } }
        do {
            let result = try await store.feed(scope: scope, reviews: reviewsOnly, page: more ? page + 1 : 1, personID: personID)
            try Task.checkCancellation()
            guard generation == request, key == requestKey else { return }
            ids = more ? ids + result.posts.map(\.id).filter { !ids.contains($0) } : result.posts.map(\.id)
            page = result.page; hasMore = result.hasMore
        } catch is CancellationError { }
        catch { if generation == request && key == requestKey { self.error = error.localizedDescription } }
    }
}

struct PostCard: View {
    @EnvironmentObject var store: AppStore
    var post: TravelPost
    var open: () -> Void
    @State private var person: Traveler?
    @State private var place: Place?
    @State private var sharing = false
    @State private var liking = false
    @State private var error: String?
    private var destination: Place? { post.visit.destination ?? store.place(post.visit.destinationId) }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Button { person = post.author } label: {
                HStack(spacing: 10) {
                    Avatar(traveler: post.author)
                    VStack(alignment: .leading, spacing: 3) { Text(post.author.name).font(.subheadline.weight(.semibold)); Text("shared a rated visit · \(post.visit.visitedAt ?? "")").font(.caption).foregroundStyle(WandrStyle.muted) }
                    Spacer()
                }
            }.buttonStyle(.plain)
            Button { place = destination } label: {
                HStack(spacing: 12) {
                    PatchEmblem(symbol: destination?.symbol ?? "mappin", size: 48)
                    VStack(alignment: .leading, spacing: 6) { Text(destination?.name ?? "Travel memory").font(.headline); SentimentPill(sentiment: post.visit.sentiment) }
                    Spacer()
                    if let score = post.visit.score { Text(String(format: "%.1f", score)).font(.title2.bold()).foregroundStyle(WandrStyle.green) }
                }.multilineTextAlignment(.leading)
            }.buttonStyle(.plain)
            if let notes = post.visit.notes, !notes.isEmpty { Button(action: open) { Text(notes).font(.subheadline).foregroundStyle(WandrStyle.muted).multilineTextAlignment(.leading).lineLimit(5) }.buttonStyle(.plain) }
            HStack(spacing: 20) {
                Button {
                    Task {
                        liking = true; defer { liking = false }
                        do { try await store.like(post) } catch { self.error = error.localizedDescription }
                    }
                } label: { Label("\(post.likeCount)", systemImage: post.liked ? "heart.fill" : "heart") }.disabled(liking).accessibilityLabel("\(post.liked ? "Unlike" : "Like") · \(post.likeCount) likes")
                Button(action: open) { Label("\(post.commentCount)", systemImage: "bubble.right") }.accessibilityLabel("Open \(post.commentCount) comments")
                Button { sharing = true } label: { Label("Share", systemImage: "square.and.arrow.up") }.disabled(store.isDemo)
                Spacer(minLength: 0)
                if let destination, store.visit(destination.id) == nil {
                    Button { Task { await store.toggleWishlist(destination) } } label: { Image(systemName: store.state?.wishlist.contains(destination.id) == true ? "bookmark.fill" : "bookmark") }.disabled(store.busy).accessibilityLabel("Save to wishlist")
                }
            }.font(.subheadline)
            if let error { Text(error).font(.caption).foregroundStyle(.red) }
        }.card()
            .sheet(item: $person) { TravelerProfileView(traveler: $0) }
            .sheet(item: $place) { PlaceDetailView(place: $0) }
            .sheet(isPresented: $sharing) { SharePostView(postID: post.id) }
    }
}

struct TravelerProfileView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let traveler: Traveler
    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                HStack(spacing: 14) { Avatar(traveler: traveler, size: 56); VStack(alignment: .leading) { Text(traveler.name).font(.title2); Text("@\(traveler.username)").font(.subheadline).foregroundStyle(WandrStyle.muted) }; Spacer() }.padding(.horizontal, 20)
                if traveler.id != store.state?.currentUser.id {
                    Button(store.state?.following.contains(traveler.id) == true ? "Following · Unfollow" : "Follow") { Task { await store.toggleFollow(traveler) } }.buttonStyle(SecondaryButton()).disabled(store.busy).padding(.horizontal, 20)
                }
                PostListView(personID: traveler.id)
            }.wandrCanvas().navigationTitle("Traveler").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

struct PeopleView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var people: [Traveler] = []
    @State private var selected: Traveler?
    @State private var query = ""
    @State private var loading = false
    @State private var error: String?
    var body: some View {
        NavigationStack {
            List {
                if loading { ProgressView("Finding travelers…") }
                if let error { Text(error).foregroundStyle(.red); Button("Try again") { Task { await load() } } }
                ForEach(people) { person in
                    HStack {
                        Button { selected = person } label: { HStack { Avatar(traveler: person); VStack(alignment: .leading) { Text(person.name); Text("@\(person.username)").font(.caption).foregroundStyle(.secondary) } } }.buttonStyle(.plain)
                        Spacer()
                        Button(store.state?.following.contains(person.id) == true ? "Following" : "Follow") { Task { await store.toggleFollow(person) } }.buttonStyle(.bordered).disabled(store.busy)
                    }.padding(.vertical, 5).listRowBackground(Color.white.opacity(0.7))
                }
                if !loading && people.isEmpty && error == nil { Text("No travelers found. Try another username.").foregroundStyle(.secondary) }
            }.searchable(text: $query, prompt: "Search usernames").scrollContentBackground(.hidden).wandrCanvas()
                .navigationTitle("Find your people").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
                .task(id: query) { do { try await Task.sleep(for: .milliseconds(250)); await load() } catch {} }
                .sheet(item: $selected) { TravelerProfileView(traveler: $0) }
        }
    }
    private func load() async {
        let search = query; loading = true; error = nil
        defer { if search == query { loading = false } }
        do { let result = try await store.discoverPeople(query: search); try Task.checkCancellation(); if search == query { people = result } }
        catch is CancellationError {} catch { if search == query { self.error = error.localizedDescription } }
    }
}

struct SharedReviewView: View {
    @EnvironmentObject var store: AppStore
    let visit: TravelVisit
    var body: some View {
        if let id = visit.postId ?? (store.isDemo ? visit.userId * 1_000_000 + visit.id : nil) { PostDetailView(postID: id) }
        else { LegacySharedReviewView(visit: visit) }
    }
}
struct LegacySharedReviewView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let visit: TravelVisit
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if let person = store.traveler(visit.userId) { HStack { Avatar(traveler: person, size: 48); VStack(alignment: .leading) { Text(person.name).font(.headline); Text(visit.visitedAt ?? "").font(.caption).foregroundStyle(WandrStyle.muted) } } }
                    Text(store.place(visit.destinationId)?.name ?? "Travel memory").font(.title2.weight(.medium))
                    SentimentPill(sentiment: visit.sentiment)
                    if let notes = visit.notes, !notes.isEmpty { Text(notes).font(.body).lineSpacing(6) }
                }.padding(24).frame(maxWidth: .infinity, alignment: .leading)
            }.wandrCanvas().navigationTitle("Shared review").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }.presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
    }
}
