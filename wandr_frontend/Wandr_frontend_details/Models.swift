import Foundation

enum Sentiment: String, Codable, CaseIterable, Identifiable {
    case good, neutral, bad
    var id: String { rawValue }
    var title: String {
        switch self { case .good: return "I liked it"; case .neutral: return "It was fine"; case .bad: return "I didn’t like it" }
    }
    var groupTitle: String {
        switch self { case .good: return "Liked it"; case .neutral: return "It was fine"; case .bad: return "Didn’t like it" }
    }
    var symbol: String {
        switch self { case .good: return "hand.thumbsup"; case .neutral: return "minus"; case .bad: return "hand.thumbsdown" }
    }
}

struct Traveler: Codable, Identifiable, Equatable {
    var id: Int
    var username: String
    var displayName: String?
    var name: String { displayName ?? username }
    var initials: String { name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined() }
}

struct Place: Codable, Identifiable, Hashable {
    var id: Int
    var name: String
    var category: String
    var subtype: String?
    var state: String?
    var country: String
    var description: String?
    var latitude: Double
    var longitude: Double
    var catalogKey: String? = nil
    var countryCode: String? = nil
    var categoryTitle: String { category == "city" ? "City" : "Place" }
    var kind: String { (subtype ?? category).replacingOccurrences(of: "_", with: " ").capitalized }
    var symbol: String {
        switch subtype {
        case "waterfall": return "water.waves"
        case "garden": return "leaf"
        case "museum": return "building.columns"
        case "urban_park": return "tree"
        case "national_park", "state_park": return "mountain.2"
        case "city", "town": return "building.2"
        default: return "mappin.and.ellipse"
        }
    }
}

struct TravelVisit: Codable, Identifiable, Equatable {
    var id: Int
    var userId: Int
    var destinationId: Int
    var sentiment: Sentiment
    var rankPosition: Int?
    var notes: String?
    var visitedAt: String?
    var audience: String
    var verifiedCheckin: Bool
    var score: Double? = nil
    var destination: Place? = nil
    var postId: Int? = nil
}

struct TravelPatch: Codable, Identifiable {
    var id: Int
    var code: String
    var name: String
    var description: String?
    var ruleType: String
    var ruleValue: String?
    var targetCount: Int
    var progress: Int
    var completed: Bool
    var awarded: Bool
    var series: String? = nil
    var difficulty: String? = nil
    var symbol: String? = nil
    var locked: Bool? = nil
    var requirements: PatchRequirements? = nil
    var matchedMembers: [String]? = nil
    var destinations: [Place]? = nil
    var countries: [PatchCountry]? = nil
    var emblem: String { locked == true ? "questionmark" : symbol ?? "star" }
    var destinationId: Int? { ruleType == "destination" ? Int(ruleValue ?? "") : nil }
}

struct TravelState: Codable {
    var currentUser: Traveler
    var destinations: [Place]
    var visits: [TravelVisit]
    var wishlist: [Int]
    var people: [Traveler]
    var following: [Int]
    var activity: [TravelVisit]
    var patches: [TravelPatch]
    var unreadNotifications: Int? = nil
    var demoSocial: DemoSocial? = nil

    func peers(for place: Place, sentiment: Sentiment) -> [TravelVisit] {
        visits.filter { visit in
            visit.destinationId != place.id && visit.sentiment == sentiment &&
            destinations.first(where: { $0.id == visit.destinationId })?.category == place.category
        }.sorted { ($0.rankPosition ?? Int.max, $0.id) < ($1.rankPosition ?? Int.max, $1.id) }
    }

    func score(for visit: TravelVisit) -> Double? {
        guard let position = visit.rankPosition else { return nil }
        if visit.userId != currentUser.id { return visit.score }
        guard let category = destinations.first(where: { $0.id == visit.destinationId })?.category else { return nil }
        let count = visits.filter { row in
            row.sentiment == visit.sentiment && destinations.first(where: { $0.id == row.destinationId })?.category == category
        }.count
        guard position >= 1 && position <= count else { return nil }
        // Integer tenths keep half-up rounding identical to the API at boundaries.
        let low = visit.sentiment == .good ? 68 : visit.sentiment == .neutral ? 33 : 0
        let high = visit.sentiment == .good ? 100 : visit.sentiment == .neutral ? 67 : 30
        if count == 1 { return Double(low + high) / 20 }
        let denominator = count - 1
        let numerator = high * denominator - (high - low) * (position - 1)
        return Double((2 * numerator + denominator) / (2 * denominator)) / 10
    }

    mutating func normalizeAllRankings() {
        for category in ["city", "point_of_interest"] {
            for sentiment in Sentiment.allCases { normalize(category: category, sentiment: sentiment) }
        }
    }

    mutating func save(_ draft: VisitSubmission, place: Place) throws {
        guard draft.expectedOrder == peers(for: place, sentiment: draft.sentiment).map(\.destinationId) else {
            throw TravelError.message("Your rankings changed. Start the comparisons again.")
        }
        guard (1...draft.expectedOrder.count + 1).contains(draft.rankPosition), draft.reviewLength <= 280,
              ["public", "friends", "private"].contains(draft.audience), draft.visitedAt <= Self.day(Date()) else {
            throw TravelError.message("Check your rating, review and visit date.")
        }
        let old = visits.first { $0.destinationId == place.id }
        guard draft.mode != "edit" || old != nil else {
            throw TravelError.message("This visit was removed. Refresh and log it again.")
        }
        visits.removeAll { $0.destinationId == place.id }
        if let old { normalize(category: place.category, sentiment: old.sentiment) }
        var rows = peers(for: place, sentiment: draft.sentiment)
        let visit = TravelVisit(id: old?.id ?? (visits.map(\.id).max() ?? 0) + 1,
                                userId: currentUser.id, destinationId: place.id, sentiment: draft.sentiment,
                                rankPosition: draft.rankPosition, notes: draft.notes, visitedAt: draft.visitedAt,
                                audience: draft.audience, verifiedCheckin: old?.verifiedCheckin == true)
        rows.insert(visit, at: draft.rankPosition - 1)
        let ids = Set(rows.map(\.destinationId))
        visits.removeAll { ids.contains($0.destinationId) }
        visits += rows.enumerated().map { index, row in var copy = row; copy.rankPosition = index + 1; return copy }
        wishlist.removeAll { $0 == place.id }
        updatePatches()
    }

    mutating func removeVisit(_ place: Place) {
        guard let visit = visits.first(where: { $0.destinationId == place.id }) else { return }
        visits.removeAll { $0.destinationId == place.id }
        normalize(category: place.category, sentiment: visit.sentiment)
        updatePatches()
    }

    private mutating func normalize(category: String, sentiment: Sentiment) {
        let ids = Set(destinations.filter { $0.category == category }.map(\.id))
        let sorted = visits.filter { ids.contains($0.destinationId) && $0.sentiment == sentiment }
            .sorted { ($0.rankPosition ?? Int.max, $0.id) < ($1.rankPosition ?? Int.max, $1.id) }
        for (index, row) in sorted.enumerated() {
            if let i = visits.firstIndex(where: { $0.id == row.id }) { visits[i].rankPosition = index + 1 }
        }
    }

    mutating func updatePatches() {
        let checked = visits.filter { $0.rankPosition != nil }.compactMap { v in destinations.first { $0.id == v.destinationId } }
        for i in patches.indices {
            let patch = patches[i]
            let count: Int
            switch patch.ruleType {
            case "total_visits": count = checked.count
            case "destination": count = checked.filter { $0.id == patch.destinationId }.count
            case "subtype_visits": count = checked.filter { $0.subtype == patch.ruleValue }.count
            case "state_visits": count = checked.filter { $0.state == patch.ruleValue }.count
            default: count = 0
            }
            patches[i].progress = min(count, patch.targetCount)
            patches[i].completed = count >= patch.targetCount
            patches[i].awarded = patch.awarded || patches[i].completed
        }
    }

    static func day(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }
}

struct LocationFix: Codable {
    var latitude: Double
    var longitude: Double
    var accuracy: Double
    var timestamp: Double
}

struct VisitSubmission: Codable {
    var sentiment: Sentiment
    var notes: String
    var audience: String
    var visitedAt: String
    var mode: String
    var rankPosition: Int
    var expectedOrder: [Int]
    var location: LocationFix?

    // Match Python's Unicode code-point count, including joined emoji.
    var reviewLength: Int { notes.unicodeScalars.count }
}

/// Binary insertion among the same category + sentiment; no invented numeric scores.
struct RankingSession {
    let order: [Int]
    private(set) var lower = 0
    private(set) var upper: Int
    private var history: [(Int, Int)] = []
    init(order: [Int]) { self.order = order; upper = order.count }
    var opponent: Int? { lower < upper ? order[(lower + upper) / 2] : nil }
    var position: Int { lower + 1 }
    var canUndo: Bool { !history.isEmpty }
    mutating func chooseNew(_ preferred: Bool) {
        guard opponent != nil else { return }
        history.append((lower, upper))
        let mid = (lower + upper) / 2
        if preferred { upper = mid } else { lower = mid + 1 }
    }
    mutating func undo() {
        guard let previous = history.popLast() else { return }
        (lower, upper) = previous
    }
}

enum TravelError: LocalizedError {
    case message(String)
    var errorDescription: String? { switch self { case .message(let message): return message } }
}

extension JSONDecoder {
    static var travel: JSONDecoder { let value = JSONDecoder(); value.keyDecodingStrategy = .convertFromSnakeCase; return value }
}
extension JSONEncoder {
    static var travel: JSONEncoder { let value = JSONEncoder(); value.keyEncodingStrategy = .convertToSnakeCase; return value }
}
