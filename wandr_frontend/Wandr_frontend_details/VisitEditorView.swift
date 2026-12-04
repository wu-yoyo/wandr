import SwiftUI

struct VisitEditorView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let place: Place
    let mode: String
    var showJacket: (() -> Void)? = nil
    @State private var sentiment: Sentiment?
    @State private var notes = ""
    @State private var audience = "public"
    @State private var date = Date()
    @State private var ranking: RankingSession?
    @State private var success = false
    @State private var saving = false
    @State private var error: String?
    @State private var earned: [TravelPatch] = []
    @State private var loaded = false
    private var reviewLength: Int { notes.unicodeScalars.count }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if success { successContent }
                    else if let ranking { comparisonContent(ranking) }
                    else { ratingContent }
                }.padding(20)
            }.wandrCanvas().navigationTitle(success ? "A new memory" : ranking == nil ? "Rate & Review" : "Find its place")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        if !success { Button(ranking == nil ? "Cancel" : "Back") { if ranking != nil { ranking = nil } else { dismiss() } }.disabled(saving) }
                    }
                }
                .onAppear { loadDraft() }
                .alert("Couldn’t save your visit", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                    Button("OK") { ranking = nil }
                } message: { Text(error ?? "") }
        }.interactiveDismissDisabled(saving)
    }

    private var ratingContent: some View {
        Group {
            VStack(alignment: .leading, spacing: 8) { Eyebrow(text: "\(place.categoryTitle) · \(place.kind)"); Text(place.name).font(.title2.weight(.medium)) }
            VStack(spacing: 14) {
                Text("How was it?").font(.headline)
                HStack(spacing: 8) {
                    ForEach(Sentiment.allCases) { value in
                        Button { sentiment = value } label: {
                            VStack(spacing: 10) {
                                Image(systemName: value.symbol).font(.title2).frame(width: 42, height: 42)
                                    .background(value == .good ? WandrStyle.green.opacity(0.12) : value == .neutral ? Color.yellow.opacity(0.18) : Color.red.opacity(0.1), in: Circle())
                                Text(value.title).font(.system(size: 11, weight: .semibold)).multilineTextAlignment(.center).frame(minHeight: 28)
                            }.frame(maxWidth: .infinity).padding(.vertical, 14).background(.white, in: RoundedRectangle(cornerRadius: 14))
                                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(sentiment == value ? WandrStyle.green : .clear, lineWidth: 2))
                        }.buttonStyle(.plain).accessibilityAddTraits(sentiment == value ? .isSelected : [])
                    }
                }
            }.padding(14).background(.black.opacity(0.025), in: RoundedRectangle(cornerRadius: 16))
            if mode != "checkin" { DatePicker("When did you go?", selection: $date, in: ...Date(), displayedComponents: .date).font(.subheadline) }
            VStack(alignment: .leading, spacing: 10) {
                HStack { Text("Your review").font(.headline); Spacer(); Text("Optional").font(.caption).foregroundStyle(WandrStyle.muted) }
                ZStack(alignment: .topLeading) {
                    TextEditor(text: $notes).frame(minHeight: 100).padding(6).scrollContentBackground(.hidden)
                    if notes.isEmpty { Text("What stood out about this place?").font(.subheadline).foregroundStyle(WandrStyle.muted).padding(13).allowsHitTesting(false) }
                }.background(.white, in: RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(WandrStyle.muted.opacity(0.2)))
                Text("\(reviewLength)/280").font(.caption2).foregroundStyle(reviewLength > 280 ? .red : WandrStyle.muted).frame(maxWidth: .infinity, alignment: .trailing)
            }
            VStack(alignment: .leading, spacing: 10) {
                Text("Who can see this?").font(.headline)
                VStack(spacing: 0) {
                    audienceOption("Public", detail: "Everyone can see your visit and review", value: "public")
                    Divider()
                    audienceOption("Followers", detail: "Share only with people who follow you", value: "friends")
                    Divider()
                    audienceOption("Only me", detail: "Keep this rating and visit private", value: "private")
                }.padding(.horizontal, 14).background(.white, in: RoundedRectangle(cornerRadius: 14))
            }
            if mode == "checkin" {
                Label("Rated visits count toward your patches.", systemImage: "seal").font(.caption).foregroundStyle(WandrStyle.muted)
            }
            Button("Continue to ranking") {
                guard let sentiment else { return }
                ranking = RankingSession(order: store.state?.peers(for: place, sentiment: sentiment).map(\.destinationId) ?? [])
            }.buttonStyle(PrimaryButton()).disabled(sentiment == nil || reviewLength > 280)
        }
    }

    private func audienceOption(_ title: String, detail: String, value: String) -> some View {
        Button { audience = value } label: {
            HStack {
                VStack(alignment: .leading, spacing: 5) { Text(title).font(.subheadline.weight(.semibold)); Text(detail).font(.caption).foregroundStyle(WandrStyle.muted) }
                Spacer()
                Image(systemName: audience == value ? "largecircle.fill.circle" : "circle").foregroundStyle(audience == value ? WandrStyle.green : WandrStyle.muted)
            }.padding(.vertical, 14).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    @ViewBuilder private func comparisonContent(_ session: RankingSession) -> some View {
        Eyebrow(text: "\(place.category == "city" ? "Cities" : "Places") · \(sentiment?.groupTitle ?? "")")
        if let opponent = session.opponent, let other = store.place(opponent) {
            Text("Which did you prefer?").font(.system(size: 29, weight: .medium, design: .rounded))
            Text("Go with your gut. We only compare places in the same category and rating group.").font(.subheadline).foregroundStyle(WandrStyle.muted)
            choice(place) { ranking?.chooseNew(true) }
            Text("OR").font(.caption.weight(.semibold)).foregroundStyle(WandrStyle.muted).frame(maxWidth: .infinity)
            choice(other) { ranking?.chooseNew(false) }
        } else {
            VStack(spacing: 18) {
                PatchEmblem(symbol: place.symbol, size: 84)
                Text(session.order.isEmpty ? "Your first in this group" : "Right where it belongs").font(.title2.weight(.medium)).multilineTextAlignment(.center)
                Text(place.name).font(.headline).multilineTextAlignment(.center)
                Text("#\(session.position) of \(session.order.count + 1)").font(.system(size: 42, weight: .medium, design: .rounded)).foregroundStyle(WandrStyle.green)
                if let sentiment { SentimentPill(sentiment: sentiment) }
                Text("Save to add this visit and rating to My Places.").font(.subheadline).foregroundStyle(WandrStyle.muted).multilineTextAlignment(.center)
            }.frame(maxWidth: .infinity).padding(.vertical, 20)
            Button { Task { await save(session) } } label: {
                HStack { if saving { ProgressView().tint(.white) }; Text(saving ? "Saving…" : "Save visit & rating") }
            }.buttonStyle(PrimaryButton()).disabled(saving || store.busy)
        }
        if session.canUndo { Button("Undo last comparison") { ranking?.undo() }.frame(maxWidth: .infinity).disabled(saving) }
    }

    private func choice(_ choice: Place, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 16) {
                PatchEmblem(symbol: choice.symbol, size: 64)
                VStack(alignment: .leading, spacing: 6) { Text(choice.name).font(.headline); Text(choice.kind).font(.caption).foregroundStyle(WandrStyle.muted) }
                Spacer(); Image(systemName: "chevron.right")
            }.padding(20).background(.white, in: RoundedRectangle(cornerRadius: 18))
                .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(WandrStyle.green.opacity(0.15)))
        }.buttonStyle(.plain)
    }

    private var successContent: some View {
        VStack(spacing: 20) {
            PatchEmblem(symbol: earned.isEmpty ? "checkmark" : place.symbol, size: 110)
            Eyebrow(text: earned.isEmpty ? "Memory saved" : "Patch earned")
            Text(earned.isEmpty ? "One more place.\nOne more story." : "A little piece of\n\(place.name).").font(.system(size: 30, weight: .medium, design: .rounded)).multilineTextAlignment(.center)
            Text(earned.isEmpty ? "Your visit and rating are in My Places." : "\(earned.count) new \(earned.count == 1 ? "patch is" : "patches are") waiting on your jacket.")
                .font(.subheadline).foregroundStyle(WandrStyle.muted).multilineTextAlignment(.center)
            Button("Done") { dismiss() }.buttonStyle(PrimaryButton())
            if !earned.isEmpty {
                Button("View my jacket") { showJacket?() }.buttonStyle(SecondaryButton())
            }
        }.frame(maxWidth: .infinity).padding(.vertical, 40)
    }

    private func loadDraft() {
        guard !loaded else { return }; loaded = true
        if let visit = store.visit(place.id) {
            sentiment = visit.sentiment; notes = visit.notes ?? ""; audience = visit.audience
            let formatter = DateFormatter(); formatter.dateFormat = "yyyy-MM-dd"
            date = formatter.date(from: visit.visitedAt ?? "") ?? Date()
        }
    }

    private func save(_ session: RankingSession) async {
        guard let sentiment, session.opponent == nil, !saving else { return }
        saving = true; defer { saving = false }
        do {
            let before = Set(store.state?.patches.filter(\.awarded).map(\.id) ?? [])
            let draft = VisitSubmission(sentiment: sentiment, notes: notes.trimmingCharacters(in: .whitespacesAndNewlines), audience: audience,
                visitedAt: TravelState.day(mode == "checkin" ? Date() : date), mode: mode, rankPosition: session.position, expectedOrder: session.order, location: nil)
            try await store.saveVisit(draft, place: place)
            earned = store.state?.patches.filter { $0.awarded && !before.contains($0.id) } ?? []
            success = true
        } catch { self.error = error.localizedDescription; await store.refresh() }
    }
}
