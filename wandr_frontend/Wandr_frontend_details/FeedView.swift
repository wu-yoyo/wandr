import SwiftUI

struct FeedView: View {
    @EnvironmentObject var store: AppStore
    @State private var reviewsOnly = false
    @State private var settings = false
    @State private var people = false
    @State private var selected: Place?
    @State private var traveler: Traveler?
    @State private var review: TravelVisit?
    private var activity: [TravelVisit] { store.visibleActivity.filter { !reviewsOnly || !($0.notes ?? "").isEmpty } }

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                ScreenHeading(eyebrow: "Better with your people", title: "Activity") { settings = true }.padding(.horizontal, 20)
                Picker("Activity type", selection: $reviewsOnly) { Text("All activity").tag(false); Text("Reviews").tag(true) }.pickerStyle(.segmented).padding(.horizontal, 20)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        Button { store.exploreFollowing = true; store.tab = 0 } label: {
                            HStack { Image(systemName: "map"); Text("Explore places from people you follow").font(.subheadline.weight(.semibold)); Spacer(); Image(systemName: "arrow.up.right") }.padding(16).background(WandrStyle.green.opacity(0.07), in: RoundedRectangle(cornerRadius: 14))
                        }
                        if activity.isEmpty {
                            EmptyState(symbol: "person.2", title: reviewsOnly ? "No reviews yet" : "Travel is better together", message: "Follow people you know to discover their favorite places and shared travel stories.", actionTitle: "Find people") { people = true }
                        }
                        ForEach(activity) { visit in
                            if let place = store.place(visit.destinationId), let author = store.traveler(visit.userId) {
                                VStack(alignment: .leading, spacing: 14) {
                                    HStack {
                                        Button { traveler = author } label: {
                                            HStack(spacing: 10) { Avatar(traveler: author); VStack(alignment: .leading, spacing: 3) { Text(author.name).font(.subheadline.weight(.semibold)); Text("shared a rated visit").font(.caption).foregroundStyle(WandrStyle.muted) } }
                                        }.buttonStyle(.plain)
                                        Spacer()
                                    }
                                    Button { selected = place } label: {
                                        HStack(spacing: 12) {
                                            PatchEmblem(symbol: place.symbol, earned: true, size: 54)
                                            VStack(alignment: .leading, spacing: 6) { Text(place.name).font(.headline).multilineTextAlignment(.leading); SentimentPill(sentiment: visit.sentiment) }
                                            Spacer(); Image(systemName: "chevron.right").font(.caption)
                                        }
                                    }.buttonStyle(.plain)
                                    if let notes = visit.notes, !notes.isEmpty {
                                        Button { review = visit } label: { Text("“\(notes)”").font(.subheadline).foregroundStyle(WandrStyle.muted).lineSpacing(3).multilineTextAlignment(.leading) }.buttonStyle(.plain)
                                    }
                                    HStack {
                                        Text(visit.visitedAt ?? "").font(.caption2).foregroundStyle(WandrStyle.muted)
                                        Spacer()
                                        if store.visit(place.id) == nil {
                                            Button { Task { await store.toggleWishlist(place) } } label: { Label(store.state?.wishlist.contains(place.id) == true ? "Saved" : "Want to go", systemImage: store.state?.wishlist.contains(place.id) == true ? "bookmark.fill" : "bookmark").font(.caption.weight(.semibold)) }.disabled(store.busy)
                                        }
                                    }
                                }.card()
                            }
                        }
                        if !activity.isEmpty { Button("Find more travelers") { people = true }.buttonStyle(SecondaryButton()) }
                    }.padding(.horizontal, 20).padding(.bottom, 24)
                }.refreshable { await store.refresh() }
            }.wandrCanvas().toolbar(.hidden, for: .navigationBar)
                .sheet(isPresented: $settings) { SettingsView() }
                .sheet(isPresented: $people) { PeopleView() }
                .sheet(item: $selected) { PlaceDetailView(place: $0) }
                .sheet(item: $traveler) { TravelerProfileView(traveler: $0) }
                .sheet(item: $review) { SharedReviewView(visit: $0) }
        }
    }
}

struct SharedReviewView: View {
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

struct TravelerProfileView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let traveler: Traveler
    @State private var place: Place?
    private var visits: [TravelVisit] { store.visibleActivity.filter { $0.userId == traveler.id } }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack(spacing: 14) { Avatar(traveler: traveler, size: 62); VStack(alignment: .leading, spacing: 4) { Text(traveler.name).font(.title2); Text("@\(traveler.username)").font(.subheadline).foregroundStyle(WandrStyle.muted) } }
                    Button(store.state?.following.contains(traveler.id) == true ? "Following · Unfollow" : "Follow") { Task { await store.toggleFollow(traveler) } }.buttonStyle(SecondaryButton()).disabled(store.busy)
                    JacketIllustration(symbols: visits.compactMap { store.place($0.destinationId)?.symbol })
                    Text("Shared visits").font(.title3.weight(.medium))
                    if visits.isEmpty { Text("No shared visits to show. Follow this traveler to see their shared activity.").font(.subheadline).foregroundStyle(WandrStyle.muted) }
                    ForEach(visits) { visit in
                        if let destination = store.place(visit.destinationId) {
                            Button { place = destination } label: {
                                VStack(alignment: .leading, spacing: 10) { Text(destination.name).font(.headline); SentimentPill(sentiment: visit.sentiment); if let notes = visit.notes, !notes.isEmpty { Text(notes).font(.subheadline).foregroundStyle(WandrStyle.muted) } }.frame(maxWidth: .infinity, alignment: .leading).card()
                            }.buttonStyle(.plain)
                        }
                    }
                }.padding(20)
            }.wandrCanvas().navigationTitle("Traveler").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
                .sheet(item: $place) { PlaceDetailView(place: $0) }
        }
    }
}

struct PeopleView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var people: [Traveler] = []
    @State private var query = ""
    @State private var loading = true
    @State private var error: String?
    var body: some View {
        NavigationStack {
            List {
                if loading { ProgressView("Finding travelers…") }
                if let error { Text(error).foregroundStyle(.red); Button("Try again") { Task { await load() } } }
                ForEach(people.filter { query.isEmpty || "\($0.name) \($0.username)".localizedCaseInsensitiveContains(query) }) { person in
                    HStack {
                        Avatar(traveler: person)
                        VStack(alignment: .leading) { Text(person.name).font(.subheadline.weight(.semibold)); Text("@\(person.username)").font(.caption).foregroundStyle(.secondary) }
                        Spacer()
                        Button(store.state?.following.contains(person.id) == true ? "Following" : "Follow") { Task { await store.toggleFollow(person) } }.buttonStyle(.bordered).disabled(store.busy)
                    }.padding(.vertical, 5).listRowBackground(Color.white.opacity(0.7))
                }
                if !loading && people.isEmpty && error == nil { Text("No other travelers yet. Create another account to start sharing places.").foregroundStyle(.secondary) }
            }.searchable(text: $query, prompt: "Find people").scrollContentBackground(.hidden).wandrCanvas()
                .navigationTitle("Find your people").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }.task { await load() }
        }
    }
    private func load() async {
        loading = true; error = nil; defer { loading = false }
        do { people = try await store.discoverPeople() } catch { self.error = error.localizedDescription }
    }
}
