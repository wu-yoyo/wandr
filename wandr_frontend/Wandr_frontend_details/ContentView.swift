import SwiftUI

struct ContentView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.scenePhase) private var scenePhase
    var body: some View {
        Group {
            if store.state != nil {
                TabView(selection: $store.tab) {
                    ExploreView().tabItem { Label("Explore", systemImage: "map") }.tag(0)
                    FeedView().tabItem { Label("Activity", systemImage: "person.2") }.tag(1)
                    MyPlacesView().tabItem { Label("My Places", systemImage: "list.bullet") }.tag(2)
                    ProfileView().tabItem { Label("Jacket", systemImage: "tshirt") }.tag(3)
                    PatchCollectionView(embedded: true).tabItem { Label("Collections", systemImage: "seal") }.tag(4)
                }.tint(WandrStyle.green).id(store.sessionID)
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
        .task(id: "\(scenePhase == .active)|\(store.sessionID)") {
            guard scenePhase == .active else { return }
            while !Task.isCancelled {
                await store.pollNotifications()
                do { try await Task.sleep(for: .seconds(15)) } catch { return }
            }
        }
    }
}

struct WelcomeView: View {
    @EnvironmentObject var store: AppStore
    @State private var auth = false
    @State private var signingIn = false
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack {
                    Text("wandr ✳").font(.system(size: 36, weight: .bold, design: .rounded)).foregroundStyle(WandrStyle.green)
                    Spacer()
                    Button("Sign in") { signingIn = true; auth = true }.buttonStyle(.bordered)
                }
                Eyebrow(text: "For the places that stay with you").padding(.top, 22)
                VStack(alignment: .leading, spacing: 0) {
                    Text("A little more").foregroundStyle(WandrStyle.ink)
                    Text("wandering.").foregroundStyle(WandrStyle.green)
                }.font(.system(size: 46, weight: .semibold, design: .rounded)).minimumScaleFactor(0.75)
                Text("Find your next favorite place. Keep the ones you love in order. Collect a little piece of everywhere you go.")
                    .font(.body).foregroundStyle(WandrStyle.muted).lineSpacing(5)
                Button("Start your journey") { signingIn = false; auth = true }.buttonStyle(PrimaryButton())
                Button("Try the offline demo") { store.openDemo() }.buttonStyle(SecondaryButton())
                Text("The offline demo is a small sample saved on this device. Sign in to explore the worldwide catalog and share with others.").font(.caption).foregroundStyle(WandrStyle.muted)
                JacketIllustration(symbols: ["water.waves", "mountain.2", "building.2", "leaf", "building.columns", "globe.americas"])
                Text("Your stories look good on you.").font(.subheadline).foregroundStyle(WandrStyle.muted).frame(maxWidth: .infinity)
                if let error = store.error { Text(error).font(.caption).foregroundStyle(.red) }
            }.padding(24)
        }.wandrCanvas().sheet(isPresented: $auth) { AuthView(startWithSignIn: signingIn) }
    }
}

struct AuthView: View {
    var startWithSignIn = false
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var register = true
    @AppStorage("wandr.server") private var server = "http://127.0.0.1:5000"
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
        }.interactiveDismissDisabled(store.busy).onAppear { register = !startWithSignIn }
    }
}
