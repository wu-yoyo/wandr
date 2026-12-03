import SwiftUI
import MapKit

struct ExploreView: View {
    @EnvironmentObject var store: AppStore
    @StateObject private var location = LocationService()
    @State private var search = ""
    @State private var mapMode = true
    @State private var selected: Place?
    @State private var settings = false
    @State private var position: MapCameraPosition = .automatic
    @State private var locationError: String?

    private var places: [Place] {
        let friendPlaces = Set(store.visibleActivity.map(\.destinationId))
        return (store.state?.destinations ?? []).filter {
            (search.isEmpty || "\($0.name) \($0.kind) \($0.country)".localizedCaseInsensitiveContains(search)) &&
            (!store.exploreFollowing || friendPlaces.contains($0.id))
        }.sorted { $0.name < $1.name }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                VStack(spacing: 12) {
                    ScreenHeading(eyebrow: store.isDemo ? "Ithaca, New York · Demo" : "Your next discovery", title: "Explore") { settings = true }
                    HStack {
                        Image(systemName: "magnifyingglass").foregroundStyle(WandrStyle.muted)
                        TextField("Search destinations", text: $search).autocorrectionDisabled().submitLabel(.search)
                        if !search.isEmpty { Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }.accessibilityLabel("Clear search") }
                    }.padding(11).background(.black.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))
                    Picker("View", selection: $mapMode) { Text("Map").tag(true); Text("List").tag(false) }.pickerStyle(.segmented)
                    HStack(spacing: 8) {
                        filter("All places", following: false)
                        filter("Following", following: true)
                        Spacer()
                        Text("\(places.count) places").font(.caption2).foregroundStyle(WandrStyle.muted)
                    }
                }.padding(.horizontal, 20)
                if places.isEmpty {
                    EmptyState(symbol: "map", title: search.isEmpty ? "More places with your people" : "No places found", message: search.isEmpty ? "Follow travelers to discover the places they’ve shared." : "Try another name or clear your filters.", actionTitle: "Show all places") { search = ""; store.exploreFollowing = false }
                    Spacer()
                } else if mapMode {
                    Map(position: $position) {
                        ForEach(places) { place in
                            Annotation(place.name, coordinate: CLLocationCoordinate2D(latitude: place.latitude, longitude: place.longitude)) {
                                Button { selected = place } label: {
                                    Image(systemName: store.visit(place.id) != nil ? "checkmark" : (store.exploreFollowing ? "person.fill" : "mappin"))
                                        .font(.system(size: 15, weight: .bold)).foregroundStyle(store.visit(place.id) != nil ? .white : WandrStyle.green)
                                        .frame(width: 36, height: 36).background(store.visit(place.id) != nil ? WandrStyle.green : .white, in: Circle())
                                        .overlay(Circle().strokeBorder(WandrStyle.green, lineWidth: 2)).shadow(color: .black.opacity(0.15), radius: 3, y: 2)
                                }.buttonStyle(.plain).accessibilityLabel("Open \(place.name)")
                            }
                        }
                    }.mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll))
                        .overlay(alignment: .bottomTrailing) {
                            Button {
                                Task {
                                    do {
                                        let fix = try await location.locate()
                                        withAnimation { position = .region(MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: fix.latitude, longitude: fix.longitude), span: MKCoordinateSpan(latitudeDelta: 0.06, longitudeDelta: 0.06))) }
                                    } catch { locationError = error.localizedDescription }
                                }
                            } label: {
                                Group { if location.requesting { ProgressView() } else { Image(systemName: "location.fill") } }
                                    .frame(width: 46, height: 46).background(.white, in: Circle()).shadow(radius: 2)
                            }.disabled(location.requesting).padding(16).accessibilityLabel("Center on my location")
                        }
                        .onAppear { focusIthacaIfAvailable() }
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(places) { place in PlaceRow(place: place) { selected = place }; Divider() }
                        }.padding(.horizontal, 20)
                    }.refreshable { await store.refresh() }
                }
            }.wandrCanvas().toolbar(.hidden, for: .navigationBar)
                .sheet(item: $selected) { PlaceDetailView(place: $0) }
                .sheet(isPresented: $settings) { SettingsView() }
                .alert("Location", isPresented: Binding(get: { locationError != nil }, set: { if !$0 { locationError = nil } })) { Button("OK", role: .cancel) {} } message: { Text(locationError ?? "") }
        }
    }
    private func filter(_ title: String, following: Bool) -> some View {
        Button { store.exploreFollowing = following; position = .automatic } label: {
            Text(title).font(.caption.weight(.semibold)).padding(.horizontal, 14).padding(.vertical, 9)
                .foregroundStyle(store.exploreFollowing == following ? .white : WandrStyle.ink)
                .background(store.exploreFollowing == following ? WandrStyle.green : Color.white.opacity(0.6), in: Capsule())
                .overlay(Capsule().strokeBorder(WandrStyle.muted.opacity(0.2), lineWidth: 1))
        }
    }
    private func focusIthacaIfAvailable() {
        if search.isEmpty && places.contains(where: { $0.name == "Ithaca Falls" }) {
            position = .region(MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 42.444, longitude: -76.495), span: MKCoordinateSpan(latitudeDelta: 0.065, longitudeDelta: 0.065)))
        }
    }
}
