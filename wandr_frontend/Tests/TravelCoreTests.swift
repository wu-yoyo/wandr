import Foundation

@main struct TravelCoreTests {
    static func main() throws {
        // Every possible insertion position, including zero/one existing place.
        for count in 0...100 {
            let order = Array(0..<count)
            for target in 0...count {
                var ranking = RankingSession(order: order)
                var decisions = 0
                while let opponent = ranking.opponent {
                    ranking.chooseNew(target <= opponent)
                    decisions += 1
                    precondition(decisions <= 8, "Insertion must stay logarithmic")
                }
                precondition(ranking.position == target + 1)
                while ranking.canUndo { ranking.undo() }
                precondition(ranking.lower == 0 && ranking.upper == count)
            }
        }
        var state = DemoData.make()
        let one = state.destinations[0], two = state.destinations[1], city = state.destinations[6]
        func draft(_ order: [Int] = [], _ rank: Int = 1, _ sentiment: Sentiment = .good, mode: String = "past") -> VisitSubmission {
            VisitSubmission(sentiment: sentiment, notes: "A memory", audience: "friends", visitedAt: TravelState.day(Date()), mode: mode, rankPosition: rank, expectedOrder: order, location: nil)
        }
        state.wishlist = [one.id]
        try state.save(draft(), place: one)
        precondition(state.wishlist.isEmpty)
        precondition(state.score(for: state.visits[0]) == 8.4)
        precondition(state.patches.contains(where: \.awarded), "All rated visits earn patches")
        try state.save(draft([one.id], 1), place: two)
        precondition(state.score(for: state.visits.first { $0.destinationId == two.id }!) == 10)
        precondition(state.score(for: state.visits.first { $0.destinationId == one.id }!) == 6.8)
        precondition(state.peers(for: city, sentiment: .good).isEmpty, "Cities and places must stay separate")
        try state.save(draft(), place: city)
        do {
            try state.save(draft(), place: one)
            preconditionFailure("Stale comparisons must fail")
        } catch {}
        precondition(state.visits.count == 3)
        try state.save(draft([], 1, .bad), place: one)
        precondition(state.visits.first { $0.destinationId == two.id }?.rankPosition == 1)
        try state.save(draft([], 1, .bad, mode: "checkin"), place: one)
        precondition(state.patches.first { $0.destinationId == one.id }?.awarded == true)
        state.removeVisit(one)
        precondition(state.patches.first { $0.destinationId == one.id }?.awarded == true, "Earned collections persist")
        let restored = try JSONDecoder.travel.decode(TravelState.self, from: JSONEncoder.travel.encode(state))
        precondition(restored.visits == state.visits)
        precondition(restored.patches.count == state.patches.count)
        var emojiReview = draft([], 1, .bad)
        emojiReview.notes = String(repeating: "👩🏽‍🚀", count: 71)
        precondition(emojiReview.notes.count == 71 && emojiReview.reviewLength == 284)
        do {
            try state.save(emojiReview, place: one)
            preconditionFailure("The client must reject reviews the API considers too long")
        } catch {}
        precondition(!state.visits.contains { $0.destinationId == one.id })
        // Decimal half-way scores must match the backend, even near zero.
        for (sentiment, count, rank, expected) in [(Sentiment.bad, 21, 20, 0.2), (.neutral, 69, 46, 4.5)] {
            var ranked = DemoData.make()
            ranked.destinations = (1...count).map { id in var place = one; place.id = id; return place }
            ranked.visits = (1...count).map { id in
                TravelVisit(id: id, userId: ranked.currentUser.id, destinationId: id, sentiment: sentiment,
                            rankPosition: id, notes: nil, visitedAt: nil, audience: "private", verifiedCheckin: false)
            }
            precondition(ranked.score(for: ranked.visits[rank - 1]) == expected)
        }
        if CommandLine.arguments.count > 1 {
            let api = try JSONDecoder.travel.decode(TravelState.self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
            precondition(!api.destinations.isEmpty)
            precondition(!api.visits.isEmpty)
            print("API snapshot decodes into the Swift models")
        }
        print("Passed 5,151 ranking insertion cases, undo, category isolation, visit edits, wishlist, patches and persistence checks")
    }
}
