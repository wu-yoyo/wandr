import SwiftUI

private struct EditorRoute: Identifiable {
    var id: String { mode }
    var mode: String
}

struct PlaceDetailView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let place: Place
    @State private var editor: EditorRoute?
    @State private var person: Traveler?
    @State private var selectedReview: TravelVisit?
    @State private var selectedPost: PostRoute?
    @State private var patch: TravelPatch?
    @State private var confirmDelete = false
    @State private var error: String?
    private var visit: TravelVisit? { store.visit(place.id) }
    private var friends: [TravelVisit] { store.visibleActivity.filter { $0.destinationId == place.id } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 8) {
                            Eyebrow(text: "\(place.categoryTitle) · \(place.kind)")
                            Text(place.name).font(.system(size: 28, weight: .medium, design: .rounded))
                            Text([place.state, place.country].compactMap { $0 }.joined(separator: ", ")).font(.caption).foregroundStyle(WandrStyle.muted)
                        }
                        Spacer(minLength: 6)
                        PatchEmblem(symbol: place.symbol, earned: visit != nil, size: 65)
                    }
                    if let description = place.description, !description.isEmpty { Text(description).font(.subheadline).foregroundStyle(WandrStyle.muted).lineSpacing(4) }
                    if visit == nil {
                        Button { Task { await store.toggleWishlist(place) } } label: {
                            Label(store.state?.wishlist.contains(place.id) == true ? "Saved to wishlist" : "Want to go", systemImage: store.state?.wishlist.contains(place.id) == true ? "bookmark.fill" : "bookmark")
                        }.buttonStyle(SecondaryButton()).disabled(store.busy)
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Make it part of your story").font(.headline)
                            Text("Check in or add a past visit. Rate it, find its place in your rankings, and make progress toward patches.").font(.subheadline).foregroundStyle(WandrStyle.muted)
                            Button("Check in & rate") { editor = EditorRoute(mode: "checkin") }.buttonStyle(PrimaryButton())
                            Button("Log a past visit") { editor = EditorRoute(mode: "past") }.buttonStyle(SecondaryButton())
                        }.card()
                    } else if let visit {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Label("Visited & rated", systemImage: "checkmark.seal")
                                    .font(.subheadline.weight(.semibold)).foregroundStyle(WandrStyle.green)
                                Spacer()
                                Text(visit.visitedAt ?? "").font(.caption).foregroundStyle(WandrStyle.muted)
                            }
                            HStack {
                                SentimentPill(sentiment: visit.sentiment)
                                Spacer()
                                if let score = store.state?.score(for: visit) { Text(String(format: "%.1f", score)).font(.title2.bold()).foregroundStyle(WandrStyle.green) }
                            }
                            if let rank = visit.rankPosition { Text("#\(rank) in \(visit.sentiment.groupTitle.lowercased())").font(.caption) }
                            if let notes = visit.notes, !notes.isEmpty { Text(notes).font(.subheadline) }
                            Label(visit.audience == "private" ? "Only you can see this visit" : visit.audience == "public" ? "Public · visible to everyone" : "Shared with your followers", systemImage: visit.audience == "private" ? "lock" : "person.2").font(.caption).foregroundStyle(WandrStyle.muted)
                            Button("Edit rating or rank again") { editor = EditorRoute(mode: "edit") }.buttonStyle(SecondaryButton())
                            if let id = visit.postId, visit.audience != "private" {
                                Button("View post & comments") { selectedPost = PostRoute(id: id) }.buttonStyle(SecondaryButton())
                            }
                            if let earned = store.state?.patches.first(where: { $0.destinationId == place.id && $0.awarded }) {
                                Button { patch = earned } label: { Label("View your patch", systemImage: "seal").frame(maxWidth: .infinity) }
                            }
                        }.card()
                    }
                    VStack(alignment: .leading, spacing: 14) {
                        Text("People you follow").font(.title3.weight(.medium))
                        if friends.isEmpty { Text("No shared visits here yet. You could be the first in your circle.").font(.subheadline).foregroundStyle(WandrStyle.muted) }
                        ForEach(friends) { review in
                            if let traveler = store.traveler(review.userId) {
                                VStack(alignment: .leading, spacing: 10) {
                                    HStack {
                                        Button { person = traveler } label: { HStack { Avatar(traveler: traveler); Text(traveler.name).font(.subheadline.weight(.semibold)) } }.buttonStyle(.plain)
                                        Spacer(); SentimentPill(sentiment: review.sentiment)
                                    }
                                    if let notes = review.notes, !notes.isEmpty {
                                        Button { selectedReview = review } label: { Text("“\(notes)”").font(.subheadline).foregroundStyle(WandrStyle.muted).multilineTextAlignment(.leading).lineLimit(3) }.buttonStyle(.plain)
                                    }
                                }.card()
                            }
                        }
                    }
                    if visit != nil { Button("Remove visit", role: .destructive) { confirmDelete = true }.font(.subheadline).frame(maxWidth: .infinity).padding(.vertical, 12).disabled(store.busy) }
                }.padding(20)
            }.wandrCanvas().navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button { dismiss() } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(WandrStyle.muted.opacity(0.6)) }.accessibilityLabel("Close place") } }
                .sheet(item: $editor) { route in
                    VisitEditorView(place: place, mode: route.mode) {
                        editor = nil
                        dismiss()
                        store.tab = 3
                    }
                }
                .sheet(item: $person) { TravelerProfileView(traveler: $0) }
                .sheet(item: $selectedReview) { SharedReviewView(visit: $0) }
                .sheet(item: $selectedPost) { PostDetailView(postID: $0.id) }
                .sheet(item: $patch) { PatchDetailView(patch: $0) }
                .confirmationDialog("Remove this visit and rating? Your other rankings will update. Earned patches stay in your collection.", isPresented: $confirmDelete, titleVisibility: .visible) {
                    Button("Remove visit", role: .destructive) { Task { do { try await store.deleteVisit(place) } catch { self.error = error.localizedDescription } } }
                }
                .alert("Couldn’t remove visit", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) { Button("OK") {} } message: { Text(error ?? "") }
        }.presentationDragIndicator(.visible)
    }
}
