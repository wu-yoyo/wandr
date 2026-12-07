import SwiftUI
import MapKit

struct ExploreView: View {
    @EnvironmentObject var store: AppStore
    var collection: TravelPatch? = nil
    @StateObject private var location = LocationService()
    @State private var search = ""
    @State private var category = ""
    @State private var mapMode = true
    @State private var selected: Place?
    @State private var settings = false
    @State private var area = DiscoveryArea.ithaca
    @State private var position: MapCameraPosition = .region(DiscoveryArea.ithaca.region)
    @State private var places: [Place] = []
    @State private var features: [MapFeature] = []
    @State private var total = 0
    @State private var page = 0
    @State private var hasMore = false
    @State private var loading = false
    @State private var error: String?
    @State private var generation = UUID()
    private var requestKey: String { "\(search)|\(category)|\(store.exploreFollowing)|\(mapMode)|\(area.bbox)|\(area.zoom)|\(store.state?.following ?? [])" }
    private var globalSearch: Bool { !mapMode && !search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        NavigationStack {
            VStack(spacing: 10) {
                controls.padding(.horizontal, 20)
                if let error {
                    HStack { Text(error).font(.caption); Button("Retry") { Task { await load() } } }.padding(.horizontal).foregroundStyle(.red)
                }
                if mapMode { discoveryMap }
                else { destinationList }
                HStack(spacing: 4) {
                    Text("Places:")
                    Link("GeoNames · CC BY 4.0", destination: URL(string: "https://www.geonames.org/")!)
                    Text("·")
                    Link("Wikidata · CC0", destination: URL(string: "https://www.wikidata.org/")!)
                }.font(.system(size: 10)).foregroundStyle(WandrStyle.muted).padding(.bottom, 4)
            }.wandrCanvas().toolbar(.hidden, for: .navigationBar)
                .sheet(item: $selected, onDismiss: { Task { await load() } }) { PlaceDetailView(place: $0) }
                .sheet(isPresented: $settings) { SettingsView() }
                .onChange(of: search) { _, value in if !value.isEmpty { mapMode = false } }
                .onAppear { if collection != nil && page == 0 { jump(.world) } }
                .task(id: requestKey) {
                    generation = UUID(); loading = true
                    do { try await Task.sleep(for: .milliseconds(300)); try Task.checkCancellation(); await load() }
                    catch { /* A newer viewport or search owns the loading indicator. */ }
                }
        }
    }

    private var controls: some View {
        VStack(spacing: 10) {
            ScreenHeading(eyebrow: store.isDemo ? "Offline sample · Sign in for the world" : "Your next discovery", title: "Explore") { settings = true }
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(WandrStyle.muted)
                TextField("Search worldwide", text: $search).autocorrectionDisabled().submitLabel(.search)
                if !search.isEmpty { Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }.accessibilityLabel("Clear search") }
            }.padding(11).background(.black.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))
            Picker("View", selection: $mapMode) { Text("Map").tag(true); Text("List").tag(false) }.pickerStyle(.segmented)
            HStack {
                Picker("Whose places", selection: $store.exploreFollowing) {
                    Text("All places").tag(false); Text("Following").tag(true)
                }.pickerStyle(.menu)
                Spacer(minLength: 0)
                Picker("Category", selection: $category) {
                    Text("Cities & places").tag(""); Text("Cities").tag("city"); Text("Places").tag("point_of_interest")
                }.pickerStyle(.menu)
            }.font(.subheadline)
            HStack {
                Button { search = ""; jump(.world) } label: { Label("World view", systemImage: "globe.americas") }
                Menu {
                    Button("Greater Ithaca") { jump(.ithaca) }
                    Button("New York City") { jump(DiscoveryArea(latitude: 40.73, longitude: -73.98, latitudeDelta: 0.28, longitudeDelta: 0.28)) }
                    Button("California") { jump(DiscoveryArea(latitude: 37.2, longitude: -119.5, latitudeDelta: 10, longitudeDelta: 10)) }
                } label: { Label("Jump to", systemImage: "arrow.turn.down.right") }
                Spacer(minLength: 0)
                if loading { ProgressView().controlSize(.small) }
                else { Text("\(total.formatted()) found").foregroundStyle(WandrStyle.muted) }
            }.font(.caption.weight(.semibold))
        }
    }

    private var discoveryMap: some View {
        Map(position: $position) {
            ForEach(features) { feature in
                Annotation(feature.name ?? "\(feature.count) places", coordinate: CLLocationCoordinate2D(latitude: feature.latitude, longitude: DiscoveryArea.wrap(feature.longitude))) {
                    Button { Task { await open(feature) } } label: {
                        Group {
                            if feature.type == "cluster" { Text(feature.count.formatted()).font(.caption.bold()) }
                            else { Image(systemName: feature.destinationID.flatMap { store.visit($0) } != nil ? "checkmark" : "mappin") }
                        }.foregroundStyle(.white).padding(10).background(WandrStyle.green, in: Circle()).overlay(Circle().stroke(.white, lineWidth: 2)).shadow(radius: 2)
                    }.accessibilityLabel(feature.name ?? "Zoom into \(feature.count) places")
                }
            }
            if store.isDemo {
                ForEach(places) { place in
                    Annotation(place.name, coordinate: CLLocationCoordinate2D(latitude: place.latitude, longitude: place.longitude)) {
                        Button { selected = place } label: { Image(systemName: store.visit(place.id) == nil ? "mappin.circle.fill" : "checkmark.circle.fill").font(.title).foregroundStyle(WandrStyle.green).background(.white, in: Circle()) }
                    }
                }
            }
        }.mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll))
            .onMapCameraChange(frequency: .onEnd) { context in area = DiscoveryArea(context.region) }
            .overlay(alignment: .top) {
                if !loading && total == 0 && error == nil { Text("No matches here. Move the map or change your filters.").font(.caption).padding(10).background(.regularMaterial, in: Capsule()).padding(8) }
            }
            .overlay(alignment: .bottomTrailing) {
                Button {
                    Task {
                        do {
                            let fix = try await location.locate()
                            jump(DiscoveryArea(latitude: fix.latitude, longitude: fix.longitude, latitudeDelta: 0.06, longitudeDelta: 0.06))
                        } catch { self.error = error.localizedDescription }
                    }
                } label: {
                    Group { if location.requesting { ProgressView() } else { Image(systemName: "location.fill") } }
                        .frame(width: 46, height: 46).background(.white, in: Circle()).shadow(radius: 2)
                }.disabled(location.requesting).padding(16).accessibilityLabel("Center on my location")
            }
    }

    private var destinationList: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                Text(globalSearch ? "Worldwide search results" : "Places in the current map area").font(.caption).foregroundStyle(WandrStyle.muted).padding(.vertical, 8)
                ForEach(places) { place in PlaceRow(place: place) { selected = place }; Divider() }
                if places.isEmpty && !loading && error == nil {
                    EmptyState(symbol: "map", title: "No places found", message: "Try another search, change your filters, or explore a different area.", actionTitle: "Explore the world") { search = ""; category = ""; store.exploreFollowing = false; jump(.world) }
                }
                if hasMore { Button("Load more places") { Task { await load(more: true) } }.buttonStyle(SecondaryButton()).disabled(loading).padding(.vertical) }
            }.padding(.horizontal, 20)
        }.refreshable { await load() }
    }
    private func jump(_ next: DiscoveryArea) {
        search = ""; mapMode = true; area = next
        withAnimation { position = .region(next.region) }
    }
    private func open(_ feature: MapFeature) async {
        if let id = feature.destinationID {
            do { selected = try await store.destination(id) } catch { self.error = error.localizedDescription }
        } else if let bounds = feature.bounds, bounds.count == 4 {
            let next = DiscoveryArea(latitude: (bounds[1] + bounds[3]) / 2, longitude: DiscoveryArea.wrap((bounds[0] + bounds[2]) / 2), latitudeDelta: max(0.001, (bounds[3] - bounds[1]) * 1.3), longitudeDelta: max(0.001, (bounds[2] - bounds[0]) * 1.3))
            if area.zoom >= 19 || (bounds[0] == bounds[2] && bounds[1] == bounds[3]) { area = next; position = .region(next.region); mapMode = false }
            else { area = next; withAnimation { position = .region(next.region) } }
        }
    }
    private func load(more: Bool = false) async {
        if more && loading { return }
        let request = UUID(); generation = request
        let key = requestKey
        loading = true; error = nil
        defer { if generation == request { loading = false } }
        do {
            let value = try await store.destinations(query: search, category: category, area: globalSearch ? nil : area, page: more ? page + 1 : 1, following: store.exploreFollowing, patchID: collection?.id)
            try Task.checkCancellation()
            guard request == generation, key == requestKey else { return }
            if more { let ids = Set(places.map(\.id)); places += value.destinations.filter { !ids.contains($0.id) } }
            else { places = value.destinations }
            features = value.map?.features ?? []; total = value.total; page = value.page; hasMore = value.hasMore
        } catch is CancellationError { }
        catch { if request == generation && key == requestKey { self.error = error.localizedDescription } }
    }
}

extension DiscoveryArea {
    init(_ region: MKCoordinateRegion) {
        latitude = region.center.latitude; longitude = region.center.longitude
        latitudeDelta = region.span.latitudeDelta; longitudeDelta = region.span.longitudeDelta
    }
    var region: MKCoordinateRegion {
        MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: latitude, longitude: longitude), span: MKCoordinateSpan(latitudeDelta: latitudeDelta, longitudeDelta: longitudeDelta))
    }
}
