import SwiftUI

struct MyPlacesView: View {
    @EnvironmentObject var store: AppStore
    @State private var section = "Visited"
    @State private var category = "point_of_interest"
    @State private var selected: Place?
    @State private var settings = false
    private var visits: [TravelVisit] { (store.state?.visits ?? []).sorted { ($0.visitedAt ?? "", $0.id) > ($1.visitedAt ?? "", $1.id) } }

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                ScreenHeading(eyebrow: "Your travel story", title: "My Places") { settings = true }
                Picker("My places", selection: $section) {
                    ForEach(["Visited", "Ranked", "Wishlist"], id: \.self) { Text($0).tag($0) }
                }.pickerStyle(.segmented)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if section == "Ranked" {
                            Picker("Ranking category", selection: $category) {
                                Text("Places").tag("point_of_interest"); Text("Cities").tag("city")
                            }.pickerStyle(.segmented).padding(.bottom, 18)
                            Text("Scores follow your order: Liked 6.8–10, Fine 3.3–6.7, Didn’t like 0–3. A single place starts at its band’s midpoint.").font(.caption).foregroundStyle(WandrStyle.muted).padding(.bottom, 10)
                            if visits.contains(where: { store.place($0.destinationId)?.category == category }) {
                                ForEach(Sentiment.allCases) { sentiment in
                                    VStack(alignment: .leading, spacing: 0) {
                                        SentimentPill(sentiment: sentiment).padding(.top, 20).padding(.bottom, 8)
                                        let rows = visits.filter { $0.sentiment == sentiment && store.place($0.destinationId)?.category == category }.sorted { ($0.rankPosition ?? Int.max) < ($1.rankPosition ?? Int.max) }
                                        if rows.isEmpty { Text("No places in this group yet").font(.caption).foregroundStyle(WandrStyle.muted).padding(.vertical, 12) }
                                        ForEach(rows) { visit in
                                            if let place = store.place(visit.destinationId) { PlaceRow(place: place, rank: visit.rankPosition) { selected = place }; Divider() }
                                        }
                                    }
                                }
                            } else { empty("No rankings here yet", message: "Log a visit and rate it to start your personal list.") }
                        } else if section == "Wishlist" {
                            let places = (store.state?.destinations ?? []).filter { store.state?.wishlist.contains($0.id) == true }.sorted { $0.name < $1.name }
                            if places.isEmpty { empty("Your next adventure starts here", message: "Save places that catch your eye. You’ll find them here when it’s time to go.") }
                            ForEach(places) { place in PlaceRow(place: place) { selected = place }; Divider() }
                        } else {
                            if visits.isEmpty { empty("Every place has a story", message: "Check in somewhere new or log a past visit. Rate it to make it part of your travel story.") }
                            ForEach(visits) { visit in
                                if let place = store.place(visit.destinationId) {
                                    PlaceRow(place: place, subtitle: "Visited · \(visit.visitedAt ?? "")", rank: visit.rankPosition) { selected = place }; Divider()
                                }
                            }
                        }
                    }.padding(.bottom, 24)
                }.refreshable { await store.refresh() }
            }.padding(.horizontal, 20).wandrCanvas().toolbar(.hidden, for: .navigationBar)
                .sheet(item: $selected) { PlaceDetailView(place: $0) }
                .sheet(isPresented: $settings) { SettingsView() }
        }
    }
    private func empty(_ title: String, message: String) -> some View {
        EmptyState(symbol: section == "Wishlist" ? "bookmark" : "map", title: title, message: message) { store.tab = 0 }
    }
}
