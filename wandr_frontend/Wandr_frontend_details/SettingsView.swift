import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var people = false
    @State private var reset = false
    var body: some View {
        NavigationStack {
            Form {
                Section("Your account") {
                    if let user = store.state?.currentUser { LabeledContent(user.name, value: "@\(user.username)") }
                    Button("Find people to follow") { people = true }
                }
                Section("Visits & ratings") {
                    Text("Every visit needs a rating. Compare cities with cities and places with places, within Liked it, It was fine, or Didn’t like it.")
                    Text("Every rated visit counts toward patches, including past and private visits. Choose Public, Followers, or Only me for each visit.")
                    Button("Map location permissions") { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } }
                }.font(.subheadline)
                if store.isDemo {
                    Section("Demo mode · On this device") {
                        Text("Your demo data is separate from your account.").font(.caption).foregroundStyle(.secondary)
                        Button("Reset demo progress", role: .destructive) { reset = true }
                    }
                } else {
                    Section("Connection") { Text(store.server).font(.caption); Button("Refresh my places") { Task { await store.refresh() } }.disabled(store.loading) }
                }
                Button(store.isDemo ? "Leave demo" : "Sign out", role: .destructive) {
                    Task { await store.signOut(); if store.state == nil { dismiss() } }
                }.disabled(store.busy)
            }.scrollContentBackground(.hidden).wandrCanvas().navigationTitle("Settings").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
                .sheet(isPresented: $people) { PeopleView() }
                .confirmationDialog("Reset your demo visits, ratings, wishlist and patches?", isPresented: $reset, titleVisibility: .visible) {
                    Button("Reset demo", role: .destructive) { store.resetDemo() }
                }
        }
    }
}
