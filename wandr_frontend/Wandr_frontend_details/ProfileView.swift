import SwiftUI

struct ProfileView: View {
    @EnvironmentObject var store: AppStore
    @State private var settings = false
    @State private var collection = false
    @State private var country = "All countries"
    @State private var review: TravelVisit?
    private var earned: [TravelPatch] {
        (store.state?.patches ?? []).filter { patch in
            patch.awarded && (country == "All countries" || patch.destinationId.flatMap { store.place($0)?.country } == country)
        }
    }
    private var countries: [String] { ["All countries"] + Array(Set(store.state?.destinations.map(\.country) ?? [])).sorted() }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    ScreenHeading(eyebrow: "My jacket", title: store.state?.currentUser.name ?? "Your jacket") { settings = true }
                    HStack {
                        VStack(alignment: .leading, spacing: 5) { Eyebrow(text: country); Text("\(earned.count) patches").font(.subheadline.weight(.semibold)) }
                        Spacer()
                        Menu { Picker("Country", selection: $country) { ForEach(countries, id: \.self) { Text($0).tag($0) } } } label: { Image(systemName: "chevron.down").frame(width: 44, height: 44) }.accessibilityLabel("Filter jacket by country")
                    }
                    JacketIllustration(symbols: earned.map { patch in patch.destinationId.flatMap { store.place($0)?.symbol } ?? "star" })
                    if earned.isEmpty { Text("Your jacket is a blank canvas.\nCheck in, rate a place, and bring a piece of it home.").font(.subheadline).foregroundStyle(WandrStyle.muted).multilineTextAlignment(.center).frame(maxWidth: .infinity) }
                    Button { collection = true } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 6) { Text("View patch collection").font(.headline); Text("\(store.state?.patches.filter(\.awarded).count ?? 0) collected · More memories ahead").font(.caption).foregroundStyle(WandrStyle.muted) }
                            Spacer(); Image(systemName: "chevron.right").font(.caption)
                        }.card()
                    }.buttonStyle(.plain)
                    if let milestone = store.state?.patches.first(where: { $0.ruleType == "total_visits" && $0.targetCount > 1 }) {
                        HStack(spacing: 12) {
                            PatchEmblem(symbol: "mappin.and.ellipse", size: 42)
                            VStack(alignment: .leading, spacing: 8) {
                                Text(milestone.name).font(.subheadline.weight(.semibold))
                                ProgressView(value: Double(milestone.progress), total: Double(max(1, milestone.targetCount))).tint(WandrStyle.green)
                                Text("\(milestone.progress) of \(milestone.targetCount) rated visits · Milestone progress").font(.caption2).foregroundStyle(WandrStyle.muted)
                            }
                        }.padding(14).background(WandrStyle.sand.opacity(0.15), in: RoundedRectangle(cornerRadius: 14))
                            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(WandrStyle.sand, style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
                    }
                    Text("Shared reviews").font(.title3.weight(.medium)).padding(.top, 5)
                    let shared = (store.state?.visits ?? []).filter { $0.audience != "private" && !($0.notes ?? "").isEmpty }
                    if shared.isEmpty { Text("Your reviews will appear here when you share them with friends.").font(.subheadline).foregroundStyle(WandrStyle.muted) }
                    ForEach(shared) { visit in
                        if let place = store.place(visit.destinationId) {
                            Button { review = visit } label: {
                                HStack(spacing: 14) { PatchEmblem(symbol: place.symbol, earned: true); VStack(alignment: .leading, spacing: 7) { Text(place.name).font(.subheadline.weight(.semibold)); SentimentPill(sentiment: visit.sentiment) }; Spacer(); Image(systemName: "chevron.right").font(.caption) }.padding(.vertical, 8)
                            }.buttonStyle(.plain)
                        }
                    }
                }.padding(.horizontal, 20).padding(.bottom, 24)
            }.refreshable { await store.refresh() }.wandrCanvas().toolbar(.hidden, for: .navigationBar)
                .sheet(isPresented: $settings) { SettingsView() }
                .sheet(isPresented: $collection) { PatchCollectionView() }
                .sheet(item: $review) { SharedReviewView(visit: $0) }
        }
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
                    PatchEmblem(symbol: symbol, size: w * 0.16).rotationEffect(.degrees(index % 2 == 0 ? -8 : 7)).position(x: positions[index].x * w, y: positions[index].y * h)
                }
            }.shadow(color: .black.opacity(0.12), radius: 8, y: 6)
        }.frame(width: 290, height: 300).frame(maxWidth: .infinity)
            .accessibilityElement(children: .ignore).accessibilityLabel(symbols.isEmpty ? "Your jacket, waiting for its first patch" : "Your travel jacket with \(symbols.count) collected patches. Up to eight displayed.")
    }
}

struct PatchCollectionView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var onlyEarned = false
    @State private var selected: TravelPatch?
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    Picker("Collection", selection: $onlyEarned) { Text("All patches").tag(false); Text("Collected").tag(true) }.pickerStyle(.segmented)
                    if onlyEarned && store.state?.patches.contains(where: \.awarded) != true { Text("Check in and rate a place to collect your first patch.").foregroundStyle(WandrStyle.muted).padding(.vertical, 30) }
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 14) {
                        ForEach((store.state?.patches ?? []).filter { !onlyEarned || $0.awarded }) { patch in
                            Button { selected = patch } label: {
                                VStack(spacing: 12) {
                                    PatchEmblem(symbol: patch.destinationId.flatMap { store.place($0)?.symbol } ?? "star", earned: patch.awarded, size: 74)
                                    Text(patch.name).font(.subheadline.weight(.semibold)).multilineTextAlignment(.center).frame(minHeight: 38)
                                    Text(patch.awarded ? "Collected" : "\(patch.progress) / \(patch.targetCount)").font(.caption).foregroundStyle(WandrStyle.muted)
                                }.frame(maxWidth: .infinity).padding(.vertical, 20).background(.white, in: RoundedRectangle(cornerRadius: 16))
                            }.buttonStyle(.plain)
                        }
                    }
                }.padding(20)
            }.wandrCanvas().navigationTitle("Patch collection").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
                .sheet(item: $selected) { PatchDetailView(patch: $0) }
        }
    }
}

struct PatchDetailView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let patch: TravelPatch
    @State private var place: Place?
    var body: some View {
        NavigationStack {
            VStack(spacing: 22) {
                Spacer()
                PatchEmblem(symbol: patch.destinationId.flatMap { store.place($0)?.symbol } ?? "star", earned: patch.awarded, size: 125)
                Eyebrow(text: patch.awarded ? "Collected" : "A memory waiting to happen")
                Text(patch.name).font(.title2.weight(.medium)).multilineTextAlignment(.center)
                Text(patch.description ?? "Keep exploring to earn this patch.").font(.subheadline).foregroundStyle(WandrStyle.muted).multilineTextAlignment(.center)
                if !patch.awarded { ProgressView(value: Double(patch.progress), total: Double(max(1, patch.targetCount))); Text("\(patch.progress) of \(patch.targetCount)").font(.caption) }
                Spacer()
                if let id = patch.destinationId, let destination = store.place(id) {
                    Button("View place") { place = destination }.buttonStyle(PrimaryButton())
                }
            }.padding(26).wandrCanvas().navigationTitle("Your collection").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
                .sheet(item: $place) { PlaceDetailView(place: $0) }
        }.presentationDragIndicator(.visible)
    }
}
