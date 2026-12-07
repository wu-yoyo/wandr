import SwiftUI

struct ProfileView: View {
    @EnvironmentObject var store: AppStore
    @State private var settings = false
    @State private var collection = false
    @State private var selected: TravelPatch?
    @State private var review: TravelVisit?
    private var earned: [TravelPatch] { (store.state?.patches ?? []).filter(\.awarded) }
    private var next: TravelPatch? {
        (store.state?.patches ?? []).filter { !$0.awarded && $0.locked != true && $0.progress > 0 }.sorted { Double($0.progress) / Double(max(1, $0.targetCount)) > Double($1.progress) / Double(max(1, $1.targetCount)) }.first
    }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    ScreenHeading(eyebrow: "My jacket", title: store.state?.currentUser.name ?? "Your jacket") { settings = true }
                    Text("A little piece of everywhere you’ve been.").font(.subheadline).foregroundStyle(WandrStyle.muted)
                    JacketIllustration(symbols: earned.map(\.emblem)) { index in selected = earned[index] }
                    HStack {
                        stat("\(store.state?.visits.count ?? 0)", "places visited")
                        stat("\(Set((store.state?.visits ?? []).compactMap { store.place($0.destinationId)?.country }).count)", "countries")
                        stat("\(earned.count)", "patches")
                    }.card()
                    if earned.isEmpty { Text("Your jacket is a blank canvas. Rate a place to bring a piece of it home.").font(.subheadline).foregroundStyle(WandrStyle.muted) }
                    Button { collection = true } label: {
                        HStack { VStack(alignment: .leading, spacing: 6) { Text("View patch collection").font(.headline); Text("\(earned.count) of \(store.state?.patches.count ?? 0) collected").font(.caption).foregroundStyle(WandrStyle.muted) }; Spacer(); Image(systemName: "chevron.right") }.card()
                    }.buttonStyle(.plain)
                    if let next {
                        Button { selected = next } label: {
                            VStack(alignment: .leading, spacing: 12) {
                                Label(next.name, systemImage: next.emblem).font(.headline)
                                ProgressView(value: Double(next.progress), total: Double(max(1, next.targetCount)))
                                Text("\(next.progress) of \(next.targetCount) · Your next little adventure").font(.caption).foregroundStyle(WandrStyle.muted)
                            }.card()
                        }.buttonStyle(.plain)
                    }
                    Text("Shared reviews").font(.title3.weight(.medium))
                    let shared = (store.state?.visits ?? []).filter { $0.audience != "private" && !($0.notes ?? "").isEmpty }
                    if shared.isEmpty { Text("Your stories will show up here when you share a review.").font(.subheadline).foregroundStyle(WandrStyle.muted) }
                    ForEach(shared) { visit in
                        if let place = store.place(visit.destinationId) {
                            Button { review = visit } label: {
                                HStack { PatchEmblem(symbol: place.symbol); VStack(alignment: .leading, spacing: 7) { Text(place.name).font(.headline); Text(visit.notes ?? "").font(.subheadline).lineLimit(2).foregroundStyle(WandrStyle.muted) }; Spacer(); Image(systemName: "chevron.right") }.card()
                            }.buttonStyle(.plain)
                        }
                    }
                }.padding(.horizontal, 20).padding(.bottom, 24)
            }.refreshable { await store.refresh() }.wandrCanvas().toolbar(.hidden, for: .navigationBar)
                .sheet(isPresented: $settings) { SettingsView() }
                .sheet(isPresented: $collection) { PatchCollectionView() }
                .sheet(item: $selected) { PatchDetailView(patch: $0) }
                .sheet(item: $review) { SharedReviewView(visit: $0) }
        }
    }
    private func stat(_ value: String, _ label: String) -> some View {
        VStack(spacing: 4) { Text(value).font(.title2.bold()); Text(label).font(.caption).foregroundStyle(WandrStyle.muted) }.frame(maxWidth: .infinity)
    }
}
struct JacketShape: Shape {
    func path(in rect: CGRect) -> Path {
        let points: [CGPoint] = [CGPoint(x: 0.39, y: 0.03), CGPoint(x: 0.25, y: 0.08), CGPoint(x: 0.02, y: 0.28), CGPoint(x: 0.15, y: 0.43), CGPoint(x: 0.22, y: 0.37), CGPoint(x: 0.22, y: 0.97), CGPoint(x: 0.78, y: 0.97), CGPoint(x: 0.78, y: 0.37), CGPoint(x: 0.85, y: 0.43), CGPoint(x: 0.98, y: 0.28), CGPoint(x: 0.75, y: 0.08), CGPoint(x: 0.61, y: 0.03)]
        var path = Path()
        path.move(to: CGPoint(x: points[0].x * rect.width, y: points[0].y * rect.height))
        for point in points.dropFirst() { path.addLine(to: CGPoint(x: point.x * rect.width, y: point.y * rect.height)) }
        path.addQuadCurve(to: CGPoint(x: 0.39 * rect.width, y: 0.03 * rect.height), control: CGPoint(x: 0.5 * rect.width, y: 0.11 * rect.height))
        path.closeSubpath()
        return path
    }
}

struct JacketIllustration: View {
    var symbols: [String]
    var onSelect: ((Int) -> Void)? = nil
    var body: some View {
        GeometryReader { geometry in
            let w = geometry.size.width
            let h = geometry.size.height
            ZStack {
                JacketShape().fill(WandrStyle.navy.opacity(symbols.isEmpty ? 0.75 : 1))
                JacketShape().stroke(WandrStyle.sand, lineWidth: 3)
                Path { path in
                    path.move(to: CGPoint(x: w * 0.5, y: h * 0.22)); path.addLine(to: CGPoint(x: w * 0.5, y: h * 0.97))
                    path.move(to: CGPoint(x: w * 0.39, y: h * 0.05)); path.addQuadCurve(to: CGPoint(x: w * 0.5, y: h * 0.22), control: CGPoint(x: w * 0.4, y: h * 0.16))
                    path.addLine(to: CGPoint(x: w * 0.33, y: h * 0.35)); path.addLine(to: CGPoint(x: w * 0.25, y: h * 0.09))
                    path.move(to: CGPoint(x: w * 0.61, y: h * 0.05)); path.addQuadCurve(to: CGPoint(x: w * 0.5, y: h * 0.22), control: CGPoint(x: w * 0.6, y: h * 0.16))
                    path.addLine(to: CGPoint(x: w * 0.67, y: h * 0.35)); path.addLine(to: CGPoint(x: w * 0.75, y: h * 0.09))
                    path.addRect(CGRect(x: w * 0.29, y: h * 0.48, width: w * 0.12, height: h * 0.13))
                    path.addRect(CGRect(x: w * 0.59, y: h * 0.48, width: w * 0.12, height: h * 0.13))
                    path.move(to: CGPoint(x: w * 0.23, y: h * 0.85)); path.addLine(to: CGPoint(x: w * 0.77, y: h * 0.85))
                }.stroke(WandrStyle.sand, style: StrokeStyle(lineWidth: 2.4, dash: [4, 3]))
                let positions: [CGPoint] = [CGPoint(x: 0.28, y: 0.44), CGPoint(x: 0.55, y: 0.46), CGPoint(x: 0.72, y: 0.43), CGPoint(x: 0.25, y: 0.68), CGPoint(x: 0.73, y: 0.69), CGPoint(x: 0.54, y: 0.81), CGPoint(x: 0.4, y: 0.61), CGPoint(x: 0.58, y: 0.66)]
                ForEach(Array(symbols.prefix(8).enumerated()), id: \.offset) { index, symbol in
                    Button { onSelect?(index) } label: { PatchEmblem(symbol: symbol, size: w * 0.16) }.buttonStyle(.plain).disabled(onSelect == nil).accessibilityLabel("Open collected patch \(index + 1)").rotationEffect(.degrees(index % 2 == 0 ? -8 : 7)).position(x: positions[index].x * w, y: positions[index].y * h)
                }
            }.shadow(color: .black.opacity(0.12), radius: 8, y: 6)
        }.frame(width: 290, height: 300).frame(maxWidth: .infinity)
            .accessibilityElement(children: .contain).accessibilityLabel(symbols.isEmpty ? "Your jacket, waiting for its first patch" : "Your travel jacket with \(symbols.count) collected patches. Up to eight displayed.")
    }
}


struct PatchCollectionView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    var embedded = false
    @State private var filter = "all"
    @State private var series = ""
    @State private var selected: TravelPatch?
    private var patches: [TravelPatch] { (store.state?.patches ?? []).filter { (series.isEmpty || $0.series == series) && (filter == "all" || (filter == "earned" ? $0.awarded : !$0.awarded)) } }
    private var seriesNames: [String] { Array(Set((store.state?.patches ?? []).compactMap(\.series))).sorted() }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    Picker("Collection", selection: $filter) { Text("All").tag("all"); Text("Collected").tag("earned"); Text("To discover").tag("unearned") }.pickerStyle(.segmented)
                    Picker("Series", selection: $series) {
                        Text("Every series").tag("")
                        ForEach(seriesNames, id: \.self) { Text($0.replacingOccurrences(of: "-", with: " ").capitalized).tag($0) }
                    }.pickerStyle(.menu)
                    if patches.isEmpty { Text("No patches here yet. Keep exploring or try another filter.").foregroundStyle(WandrStyle.muted).padding(.vertical, 30) }
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 14) {
                        ForEach(patches) { patch in
                            Button { selected = patch } label: {
                                VStack(spacing: 12) {
                                    PatchEmblem(symbol: patch.emblem, earned: patch.awarded, size: 74)
                                    Text(patch.name).font(.subheadline.weight(.semibold)).multilineTextAlignment(.center).frame(minHeight: 38)
                                    Text(patch.awarded ? "Collected" : patch.locked == true ? "Secret · Follow the hint" : "\(patch.progress) / \(patch.targetCount)").font(.caption).foregroundStyle(WandrStyle.muted)
                                    if patch.locked != true { ProgressView(value: Double(patch.progress), total: Double(max(1, patch.targetCount))).padding(.horizontal) }
                                }.frame(maxWidth: .infinity).padding(.vertical, 20).background(.white, in: RoundedRectangle(cornerRadius: 16))
                            }.buttonStyle(.plain)
                        }
                    }
                }.padding(20)
            }.refreshable { await store.refresh() }.wandrCanvas().navigationTitle("Patch collection").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { if embedded { InboxButton() } else { Button("Done") { dismiss() } } } }
                .sheet(item: $selected) { PatchDetailView(patch: $0) }
        }
    }
}

struct PatchDetailView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let patch: TravelPatch
    @State private var detail: TravelPatch?
    @State private var place: Place?
    @State private var explore = false
    @State private var loading = false
    @State private var error: String?
    private var current: TravelPatch { detail ?? store.state?.patches.first { $0.id == patch.id } ?? patch }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(spacing: 16) {
                        PatchEmblem(symbol: current.emblem, earned: current.awarded, size: 110)
                        Eyebrow(text: current.awarded ? "Collected" : current.locked == true ? "A secret to discover" : "A memory waiting to happen")
                        Text(current.name).font(.title2.weight(.medium)).multilineTextAlignment(.center)
                        Text(current.description ?? "Keep exploring to earn this patch.").font(.subheadline).foregroundStyle(WandrStyle.muted).multilineTextAlignment(.center)
                        if let difficulty = current.difficulty { Text(difficulty.capitalized).font(.caption).foregroundStyle(WandrStyle.muted) }
                    }.frame(maxWidth: .infinity)
                    if loading { ProgressView("Loading collection…") }
                    if let error { Text(error).foregroundStyle(.red); Button("Retry") { Task { await load() } } }
                    if current.locked != true {
                        ProgressView(value: Double(current.progress), total: Double(max(1, current.targetCount)))
                        Text("\(current.progress) of \(current.targetCount) · \(current.awarded ? "Award stays in your collection" : "Rated visits count, including past visits")").font(.caption).foregroundStyle(WandrStyle.muted)
                        if let countries = current.countries, !countries.isEmpty {
                            Text("Country checklist").font(.headline)
                            ForEach(countries) { country in
                                Label(country.name, systemImage: current.matchedMembers?.contains(country.code) == true ? "checkmark.circle.fill" : "circle").font(.subheadline)
                            }
                        }
                        if let destinations = current.destinations, !destinations.isEmpty {
                            Text("Places in this collection").font(.headline)
                            ForEach(destinations) { destination in
                                HStack {
                                    Image(systemName: store.visit(destination.id) != nil ? "checkmark.circle.fill" : "circle").foregroundStyle(WandrStyle.green)
                                    PlaceRow(place: destination) { place = destination }
                                }
                            }
                        }
                        if let id = current.destinationId, let destination = store.place(id) {
                            Button("View place") { place = destination }.buttonStyle(PrimaryButton())
                        }
                        if !store.isDemo {
                            Button("Explore qualifying places") { explore = true }.buttonStyle(PrimaryButton()).disabled(loading || detail == nil)
                        }
                    }
                }.padding(24)
            }.wandrCanvas().navigationTitle("Your collection").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
                .task { await load() }
                .sheet(item: $place, onDismiss: { Task { await load() } }) { PlaceDetailView(place: $0) }
                .sheet(isPresented: $explore, onDismiss: { Task { await load() } }) { CollectionExploreView(patch: current) }
        }.presentationDragIndicator(.visible)
    }
    private func load() async {
        loading = true; error = nil; defer { loading = false }
        do { detail = try await store.patchDetail(patch) }
        catch is CancellationError {} catch { self.error = error.localizedDescription }
    }
}

struct CollectionExploreView: View {
    @Environment(\.dismiss) private var dismiss
    let patch: TravelPatch
    var body: some View {
        VStack(spacing: 0) {
            HStack { Text(patch.name).font(.headline); Spacer(); Button("Done") { dismiss() } }.padding()
            ExploreView(collection: patch)
        }.wandrCanvas()
    }
}
