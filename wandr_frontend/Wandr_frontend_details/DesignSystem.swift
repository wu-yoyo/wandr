import SwiftUI

enum WandrStyle {
    static let cream = Color(red: 0.96, green: 0.95, blue: 0.91)
    static let green = Color(red: 0.14, green: 0.36, blue: 0.28)
    static let ink = Color(red: 0.10, green: 0.14, blue: 0.12)
    static let muted = Color(red: 0.43, green: 0.48, blue: 0.45)
    static let sand = Color(red: 0.91, green: 0.85, blue: 0.70)
    static let navy = Color(red: 0.14, green: 0.23, blue: 0.30)
}

struct PrimaryButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity).padding(.vertical, 16)
            .foregroundStyle(.white).background(WandrStyle.green.opacity(enabled ? (configuration.isPressed ? 0.75 : 1) : 0.35), in: RoundedRectangle(cornerRadius: 13))
    }
}
struct SecondaryButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity).padding(.vertical, 14)
            .foregroundStyle(WandrStyle.green).background(WandrStyle.green.opacity(configuration.isPressed ? 0.12 : 0.06), in: RoundedRectangle(cornerRadius: 13))
    }
}

struct Eyebrow: View {
    var text: String
    var body: some View { Text(text.uppercased()).font(.system(size: 11, weight: .bold, design: .rounded)).tracking(1.6).foregroundStyle(WandrStyle.green) }
}

struct ScreenHeading: View {
    var eyebrow: String
    var title: String
    var settings: () -> Void
    var body: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 5) {
                Eyebrow(text: eyebrow)
                Text(title).font(.system(size: 32, weight: .medium, design: .rounded)).foregroundStyle(WandrStyle.ink)
            }
            Spacer()
            InboxButton()
            Button(action: settings) { Image(systemName: "gearshape").font(.title3).padding(13).background(WandrStyle.green.opacity(0.07), in: Circle()) }
                .accessibilityLabel("Settings")
        }.padding(.top, 14)
    }
}

struct PatchEmblem: View {
    var symbol: String
    var earned = true
    var size: CGFloat = 48
    var body: some View {
        ZStack {
            Circle().fill(earned ? WandrStyle.sand : Color.gray.opacity(0.07))
            Circle().strokeBorder(earned ? Color.white.opacity(0.8) : Color.gray.opacity(0.18), style: StrokeStyle(lineWidth: 2, dash: [2, 2])).padding(2)
            Image(systemName: symbol).font(.system(size: size * 0.40, weight: .medium)).foregroundStyle(earned ? WandrStyle.green : .gray.opacity(0.35))
        }.frame(width: size, height: size)
            .shadow(color: .black.opacity(earned ? 0.06 : 0), radius: 3, y: 2)
            .accessibilityHidden(true)
    }
}

struct SentimentPill: View {
    var sentiment: Sentiment
    var body: some View {
        Label(sentiment.groupTitle, systemImage: sentiment.symbol).font(.system(size: 11, weight: .semibold))
            .padding(.horizontal, 9).padding(.vertical, 5)
            .foregroundStyle(color).background(color.opacity(0.1), in: Capsule())
    }
    var color: Color { sentiment == .good ? WandrStyle.green : sentiment == .neutral ? Color(red: 0.58, green: 0.43, blue: 0.18) : Color(red: 0.6, green: 0.26, blue: 0.3) }
}

struct Avatar: View {
    var traveler: Traveler
    var size: CGFloat = 36
    var body: some View {
        Text(traveler.initials).font(.system(size: size * 0.35, weight: .bold)).foregroundStyle(.white)
            .frame(width: size, height: size).background(traveler.id % 2 == 0 ? Color(red: 0.78, green: 0.46, blue: 0.35) : Color(red: 0.45, green: 0.57, blue: 0.67), in: Circle())
            .accessibilityLabel(traveler.name)
    }
}

struct EmptyState: View {
    var symbol: String
    var title: String
    var message: String
    var actionTitle = "Explore places"
    var action: () -> Void
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: symbol).font(.system(size: 38, weight: .light)).foregroundStyle(WandrStyle.green.opacity(0.65)).padding(.bottom, 8)
            Text(title).font(.title3.weight(.semibold))
            Text(message).font(.subheadline).foregroundStyle(WandrStyle.muted).multilineTextAlignment(.center)
            Button(actionTitle, action: action).buttonStyle(SecondaryButton()).padding(.top, 8)
        }.frame(maxWidth: .infinity).padding(.horizontal, 26).padding(.vertical, 45)
    }
}

struct PlaceRow: View {
    @EnvironmentObject var store: AppStore
    var place: Place
    var subtitle: String? = nil
    var rank: Int? = nil
    var open: () -> Void
    var body: some View {
        HStack(spacing: 12) {
            Button(action: open) {
                HStack(spacing: 12) {
                    if let rank { Text("\(rank)").font(.subheadline.weight(.semibold)).foregroundStyle(WandrStyle.muted).frame(width: 22) }
                    PatchEmblem(symbol: place.symbol, earned: store.visit(place.id) != nil)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(place.name).font(.subheadline.weight(.semibold)).foregroundStyle(WandrStyle.ink).multilineTextAlignment(.leading)
                        Text(subtitle ?? place.kind).font(.caption).foregroundStyle(WandrStyle.muted)
                        if let visit = store.visit(place.id) { SentimentPill(sentiment: visit.sentiment) }
                        else if let friend = store.visibleActivity.first(where: { $0.destinationId == place.id }), let traveler = store.traveler(friend.userId) {
                            HStack(spacing: 5) { Avatar(traveler: traveler, size: 20); Text("\(traveler.name.components(separatedBy: " ").first ?? traveler.name) \(friend.sentiment == .good ? "liked it" : "visited")").font(.system(size: 10, weight: .semibold)).foregroundStyle(WandrStyle.green) }
                        }
                    }
                    Spacer(minLength: 0)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            if let visit = store.visit(place.id), let score = store.state?.score(for: visit) {
                Text(String(format: "%.1f", score)).font(.headline).foregroundStyle(WandrStyle.green).padding(10).background(WandrStyle.green.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
            }
            if store.visit(place.id) == nil {
                Button { Task { await store.toggleWishlist(place) } } label: {
                    Image(systemName: store.state?.wishlist.contains(place.id) == true ? "bookmark.fill" : "bookmark").font(.title3).frame(width: 44, height: 44)
                }.disabled(store.busy).accessibilityLabel(store.state?.wishlist.contains(place.id) == true ? "Remove from wishlist" : "Save to wishlist")
            } else { Image(systemName: "chevron.right").font(.caption).foregroundStyle(WandrStyle.muted) }
        }.padding(.vertical, 10)
    }
}

extension View {
    func wandrCanvas() -> some View { self.background(WandrStyle.cream).foregroundStyle(WandrStyle.ink).tint(WandrStyle.green) }
    func card() -> some View { self.padding(16).background(.white, in: RoundedRectangle(cornerRadius: 16)) }
}
