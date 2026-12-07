import SwiftUI

struct PostDetailView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let postID: Int
    @State private var comments: [PostComment] = []
    @State private var text = ""
    @State private var page = 0
    @State private var hasMore = false
    @State private var loading = true
    @State private var saving = false
    @State private var available = false
    @State private var error: String?
    @State private var notice: String?
    @State private var pendingDelete: PostComment?
    private var post: TravelPost? { available ? store.posts[postID] : nil }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if loading { ProgressView("Loading conversation…") }
                    if let error { Text(error).foregroundStyle(.red); Button("Retry") { Task { await load() } } }
                    if let post {
                        PostCard(post: post) {}
                        Text("Comments").font(.title3.weight(.semibold))
                        ForEach(comments) { comment in
                            HStack(alignment: .top, spacing: 10) {
                                Avatar(traveler: comment.author, size: 30)
                                VStack(alignment: .leading, spacing: 5) { Text(comment.author.name).font(.subheadline.bold()); Text(comment.text).font(.subheadline); Text(String(comment.createdAt.prefix(10))).font(.caption2).foregroundStyle(WandrStyle.muted) }
                                Spacer(minLength: 0)
                                if comment.author.id == store.state?.currentUser.id || post.author.id == store.state?.currentUser.id {
                                    Button { pendingDelete = comment } label: { Image(systemName: "trash").font(.caption) }.disabled(saving).accessibilityLabel("Delete comment")
                                }
                            }.padding(.vertical, 6)
                        }
                        if comments.isEmpty && !loading { Text("Start the conversation.").foregroundStyle(WandrStyle.muted) }
                        if hasMore { Button("Load more comments") { Task { await loadComments(more: true) } }.disabled(loading || saving) }
                        TextField("Add a comment…", text: $text, axis: .vertical).lineLimit(2...6).padding(12).background(.white, in: RoundedRectangle(cornerRadius: 12))
                        HStack {
                            Text("\(text.unicodeScalars.count) / 1,000").font(.caption).foregroundStyle(WandrStyle.muted)
                            Spacer()
                            Button(saving ? "Sending…" : "Post comment") { Task { await submit() } }.buttonStyle(.borderedProminent)
                                .disabled(saving || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || text.unicodeScalars.count > 1000)
                        }
                        if let notice { Text(notice).font(.caption).foregroundStyle(WandrStyle.green) }
                    }
                }.padding(20)
            }.refreshable { await load() }.wandrCanvas().navigationTitle("Shared visit").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
                .task { await load() }
                .confirmationDialog("Delete this comment?", isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }), titleVisibility: .visible) {
                    Button("Delete comment", role: .destructive) {
                        guard let comment = pendingDelete else { return }; pendingDelete = nil
                        Task {
                            saving = true; defer { saving = false }
                            do { try await store.deleteComment(comment, from: postID); comments.removeAll { $0.id == comment.id } }
                            catch { self.error = error.localizedDescription }
                        }
                    }
                }
        }
    }
    private func load() async {
        loading = true; error = nil; available = false
        do { _ = try await store.post(postID); available = true; await loadComments() }
        catch is CancellationError {} catch { self.error = error.localizedDescription }
        loading = false
    }
    private func loadComments(more: Bool = false) async {
        loading = true; defer { loading = false }
        do {
            let result = try await store.comments(postID, page: more ? page + 1 : 1)
            comments = more ? comments + result.comments.filter { row in !comments.contains { $0.id == row.id } } : result.comments
            page = result.page; hasMore = result.hasMore
        } catch is CancellationError {} catch { self.error = error.localizedDescription }
    }
    private func submit() async {
        saving = true; error = nil; notice = nil; defer { saving = false }
        do {
            try await store.addComment(text.trimmingCharacters(in: .whitespacesAndNewlines), to: postID)
            text = ""; notice = "Comment posted."; await loadComments()
        } catch { self.error = error.localizedDescription }
    }
}

struct SharePostView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let postID: Int
    @State private var query = ""
    @State private var people: [Traveler] = []
    @State private var loading = false
    @State private var sending = false
    @State private var sent: Set<Int> = []
    @State private var error: String?
    var body: some View {
        NavigationStack {
            List {
                if let url = store.shareURL(postID) {
                    Section { ShareLink(item: url) { Label("Share link", systemImage: "square.and.arrow.up") }; Text("People opening this link will sign in to Wandr. Your visit’s privacy settings still apply.").font(.caption).foregroundStyle(.secondary) }
                }
                Section("Send to a traveler’s inbox") {
                    if loading { ProgressView() }
                    if let error { Text(error).foregroundStyle(.red) }
                    ForEach(people) { person in
                        HStack {
                            Avatar(traveler: person)
                            VStack(alignment: .leading) { Text(person.name); Text("@\(person.username)").font(.caption).foregroundStyle(.secondary) }
                            Spacer()
                            Button(sent.contains(person.id) ? "Sent" : "Send") {
                                Task {
                                    sending = true; error = nil; defer { sending = false }
                                    do { try await store.share(postID, with: person); sent.insert(person.id) }
                                    catch { self.error = error.localizedDescription }
                                }
                            }.buttonStyle(.bordered).disabled(sending || sent.contains(person.id))
                        }
                    }
                    if !loading && people.isEmpty { Text("No travelers found. Search for a username.").foregroundStyle(.secondary) }
                }
            }.searchable(text: $query, prompt: "Search usernames").scrollContentBackground(.hidden).wandrCanvas()
                .navigationTitle("Share visit").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
                .task(id: query) {
                    let search = query; loading = true
                    defer { if search == query { loading = false } }
                    do { try await Task.sleep(for: .milliseconds(250)); let result = try await store.discoverPeople(query: search); try Task.checkCancellation(); if search == query { people = result; error = nil } }
                    catch is CancellationError {} catch { if search == query { self.error = error.localizedDescription } }
                }
        }
    }
}

struct InboxButton: View {
    @EnvironmentObject var store: AppStore
    @State private var open = false
    var body: some View {
        Button { open = true } label: {
            Image(systemName: "bell").font(.title3).frame(width: 44, height: 44).background(WandrStyle.green.opacity(0.07), in: Circle())
                .overlay(alignment: .topTrailing) { if store.unreadCount > 0 { Circle().fill(.red).frame(width: 10, height: 10).padding(4) } }
        }.accessibilityLabel("Notifications, \(store.unreadCount) unread")
            .sheet(isPresented: $open) { NotificationsView() }
    }
}

struct NotificationsView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var rows: [TravelNotification] = []
    @State private var latestID = 0
    @State private var page = 0
    @State private var hasMore = false
    @State private var loading = false
    @State private var marking = false
    @State private var error: String?
    @State private var selected: PostRoute?
    var body: some View {
        NavigationStack {
            List {
                if let error { Text(error).foregroundStyle(.red); Button("Retry") { Task { await load() } } }
                if loading { ProgressView() }
                if !loading && rows.isEmpty && error == nil { Text(store.isDemo ? "Sign in to receive activity from other travelers." : "You’re all caught up. Rankings, likes, comments, and shared visits will appear here.").foregroundStyle(.secondary) }
                ForEach(rows) { row in
                    Button { selected = PostRoute(id: row.postId) } label: {
                        HStack(spacing: 12) {
                            Avatar(traveler: row.actor)
                            VStack(alignment: .leading, spacing: 5) { Text(row.message).font(.subheadline); Text(String(row.createdAt.prefix(10))).font(.caption).foregroundStyle(.secondary) }
                            Spacer()
                            if !row.read { Circle().fill(.red).frame(width: 8, height: 8).accessibilityLabel("Unread") }
                        }.padding(.vertical, 6)
                    }.buttonStyle(.plain)
                }
                if hasMore { Button("Load more notifications") { Task { await load(more: true) } }.disabled(loading) }
            }.scrollContentBackground(.hidden).wandrCanvas().navigationTitle("Notifications").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Mark read") { Task { await markRead() } }.disabled(marking || loading || latestID == 0) }
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                }.task { await load() }.refreshable { await load() }
                .sheet(item: $selected) { PostDetailView(postID: $0.id) }
        }
    }
    private func load(more: Bool = false) async {
        guard !loading else { return }; loading = true; error = nil; defer { loading = false }
        do {
            let result = try await store.notifications(page: more ? page + 1 : 1)
            rows = more ? rows + result.notifications.filter { next in !rows.contains { $0.id == next.id } } : result.notifications
            // Keep the first-page cutoff: new arrivals must not be marked read accidentally.
            if !more { latestID = result.latestId }
            page = result.page; hasMore = result.hasMore
        } catch is CancellationError {} catch { self.error = error.localizedDescription }
    }
    private func markRead() async {
        let cutoff = latestID; marking = true; defer { marking = false }
        do { try await store.markRead(through: cutoff); for i in rows.indices where rows[i].id <= cutoff { rows[i].read = true } }
        catch { self.error = error.localizedDescription }
    }
}
