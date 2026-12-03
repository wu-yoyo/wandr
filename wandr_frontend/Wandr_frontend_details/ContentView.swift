import SwiftUI

struct ContentView: View {
    @EnvironmentObject var store: AppStore
    var body: some View {
        Group {
            if store.state != nil {
                TabView(selection: $store.tab) {
                    ExploreView().tabItem { Label("Explore", systemImage: "map") }.tag(0)
                    FeedView().tabItem { Label("Activity", systemImage: "person.2") }.tag(1)
                    MyPlacesView().tabItem { Label("My Places", systemImage: "list.bullet") }.tag(2)
                    ProfileView().tabItem { Label("Jacket", systemImage: "tshirt") }.tag(3)
                }.tint(WandrStyle.green)
            } else if store.signedIn {
                VStack(spacing: 20) {
                    if store.loading { ProgressView("Getting your places…") }
                    else {
                        Text("Let’s get you connected").font(.title2)
                        Text(store.error ?? "Your places will appear when your server is available.").multilineTextAlignment(.center)
                        Button("Try again") { Task { await store.refresh() } }.buttonStyle(PrimaryButton())
                        Button("Sign out") { Task { await store.signOut() } }
                    }
                }.padding(30).frame(maxWidth: .infinity, maxHeight: .infinity).wandrCanvas()
            } else { WelcomeView() }
        }.alert("Something needs attention", isPresented: Binding(get: { store.error != nil && store.state != nil }, set: { if !$0 { store.error = nil } })) {
            Button("OK") { store.error = nil }
        } message: { Text(store.error ?? "") }
    }
}

struct WelcomeView: View {
    @EnvironmentObject var store: AppStore
    @State private var auth = false
    var body: some View {
        VStack(spacing: 24) {
            Spacer()
            PatchEmblem(symbol: "globe.americas", size: 100)
            Text("wandr").font(.system(size: 58, weight: .medium, design: .rounded))
            Text("Go places.\nFind your favorites.").font(.title2).multilineTextAlignment(.center)
            Text("A travel journal, a collection of memories,\nand recommendations from your people.")
                .font(.subheadline).foregroundStyle(WandrStyle.muted).multilineTextAlignment(.center)
            Spacer()
            Button("Get started") { auth = true }.buttonStyle(PrimaryButton())
            Button("Explore the demo") { store.openDemo() }.buttonStyle(SecondaryButton())
            Text("Demo progress stays on this device.").font(.caption).foregroundStyle(WandrStyle.muted)
            if let error = store.error { Text(error).font(.caption).foregroundStyle(.red) }
        }.padding(26).padding(.bottom, 16).frame(maxWidth: .infinity).wandrCanvas()
            .sheet(isPresented: $auth) { AuthView() }
    }
}

struct AuthView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var register = true
    @State private var server = "http://127.0.0.1:5000"
    @State private var username = ""
    @State private var name = ""
    @State private var password = ""
    @State private var error: String?
    var body: some View {
        NavigationStack {
            Form {
                Picker("Account", selection: $register) { Text("Create account").tag(true); Text("Sign in").tag(false) }.pickerStyle(.segmented)
                Section {
                    if register { TextField("Your name", text: $name).textContentType(.name) }
                    TextField("Username", text: $username).textContentType(.username).textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField("Password", text: $password).textContentType(register ? .newPassword : .password)
                }
                Section("Development server") {
                    TextField("Server URL", text: $server).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Text("Use 127.0.0.1 in the simulator. On your iPhone, use your Mac’s local hostname, for example http://your-mac.local:5000.").font(.caption).foregroundStyle(.secondary)
                }
                if let error { Text(error).foregroundStyle(.red) }
                Button {
                    Task {
                        do { try await store.signIn(server: server, username: username, password: password, name: name, register: register); dismiss() }
                        catch { self.error = error.localizedDescription }
                    }
                } label: { HStack { if store.busy { ProgressView() }; Text(register ? "Start wandering" : "Sign in") }.frame(maxWidth: .infinity) }
                    .disabled(store.busy || username.isEmpty || password.isEmpty || (register && name.isEmpty))
            }.scrollContentBackground(.hidden).wandrCanvas().navigationTitle(register ? "Make yourself at home" : "Welcome back")
                .navigationBarTitleDisplayMode(.inline).toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(store.busy) } }
        }.interactiveDismissDisabled(store.busy)
    }
}
