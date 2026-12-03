import Foundation

enum DemoData {
    static func make() -> TravelState {
        let user = Traveler(id: 1, username: "alex", displayName: "Alex Chen")
        let maya = Traveler(id: 2, username: "maya", displayName: "Maya Patel")
        let jordan = Traveler(id: 3, username: "jordan", displayName: "Jordan Lee")
        let places: [Place] = [
            Place(id: 1, name: "Ithaca Falls", category: "point_of_interest", subtype: "waterfall", state: "New York", country: "United States", description: "A little wild, right in town. Follow Fall Creek to a wide curtain of water framed by the gorge.", latitude: 42.4529, longitude: -76.4912),
            Place(id: 2, name: "Cornell Botanic Gardens", category: "point_of_interest", subtype: "garden", state: "New York", country: "United States", description: "Take the slow route through gardens, wooded trails, and a living collection on Cornell’s campus.", latitude: 42.4495, longitude: -76.4728),
            Place(id: 3, name: "Ithaca Commons", category: "point_of_interest", subtype: "landmark", state: "New York", country: "United States", description: "The heart of downtown: local shops, places to eat, and a pedestrian street made for wandering.", latitude: 42.4398, longitude: -76.4969),
            Place(id: 4, name: "Stewart Park", category: "point_of_interest", subtype: "urban_park", state: "New York", country: "United States", description: "Room to breathe at the southern end of Cayuga Lake. Come for a walk and stay for the sunset.", latitude: 42.4617, longitude: -76.5055),
            Place(id: 5, name: "Johnson Museum of Art", category: "point_of_interest", subtype: "museum", state: "New York", country: "United States", description: "Art from around the world, striking architecture, and a beautiful view over Ithaca.", latitude: 42.4508, longitude: -76.4861),
            Place(id: 6, name: "Buttermilk Falls State Park", category: "point_of_interest", subtype: "state_park", state: "New York", country: "United States", description: "Follow the gorge past cascades and pools, with a big waterfall waiting at the entrance.", latitude: 42.4177, longitude: -76.5213),
            Place(id: 7, name: "Ithaca", category: "city", subtype: "town", state: "New York", country: "United States", description: "Gorges, lake days, and a college town with a lot to discover.", latitude: 42.4430, longitude: -76.5019),
            Place(id: 8, name: "New York City", category: "city", subtype: "city", state: "New York", country: "United States", description: "A city of neighborhoods, each with its own stories, flavors, and favorite corners.", latitude: 40.7128, longitude: -74.006)
        ]
        let day = TravelState.day(Date().addingTimeInterval(-86400))
        let activity = [
            TravelVisit(id: 101, userId: 2, destinationId: 2, sentiment: .good, rankPosition: 1, notes: "The herb garden is such a peaceful little escape. Go in the late afternoon.", visitedAt: day, audience: "friends", verifiedCheckin: true),
            TravelVisit(id: 102, userId: 3, destinationId: 6, sentiment: .good, rankPosition: 1, notes: "Worth every step of the gorge trail.", visitedAt: day, audience: "friends", verifiedCheckin: true),
            TravelVisit(id: 103, userId: 2, destinationId: 4, sentiment: .good, rankPosition: 2, notes: "Bring a picnic and watch the light on the lake.", visitedAt: day, audience: "friends", verifiedCheckin: true),
            TravelVisit(id: 104, userId: 2, destinationId: 1, sentiment: .neutral, rankPosition: 1, notes: "A quick stop after the rain.", visitedAt: day, audience: "friends", verifiedCheckin: false),
            TravelVisit(id: 105, userId: 3, destinationId: 2, sentiment: .good, rankPosition: 2, notes: nil, visitedAt: day, audience: "friends", verifiedCheckin: true)
        ]
        var patches = places.map { place in
            TravelPatch(id: place.id, code: "place_\(place.id)", name: place.name,
                        description: "Check in at \(place.name).", ruleType: "destination", ruleValue: String(place.id),
                        targetCount: 1, progress: 0, completed: false, awarded: false)
        }
        patches.append(TravelPatch(id: 100, code: "explorer", name: "Visit 10 destinations", description: "Ten places. Ten stories. Check in to earn your Explorer patch.", ruleType: "total_visits", ruleValue: nil, targetCount: 10, progress: 0, completed: false, awarded: false))
        return TravelState(currentUser: user, destinations: places, visits: [], wishlist: [], people: [user, maya, jordan], following: [2, 3], activity: activity, patches: patches)
    }
}
