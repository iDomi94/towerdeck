import SwiftUI

struct NotificationsView: View {
    @Environment(AppModel.self) private var model
    @State private var archived = false
    @State private var state = Loadable<[UnraidNotification]>()

    var body: some View {
        let s = model.strings
        VStack(spacing: 0) {
            Picker("", selection: $archived) {
                Text(s.unread).tag(false)
                Text(s.archived).tag(true)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.bottom, 8)

            LoadView(state: state, reload: load) { items in
                List {
                    if items.isEmpty {
                        ContentUnavailableView(s.notificationsEmpty, systemImage: "bell.slash")
                            .listRowBackground(Color.clear)
                    }
                    ForEach(items) { n in
                        NotificationRow(n: n)
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                if !model.readOnly {
                                    if archived {
                                        Button(s.delete, systemImage: "trash", role: .destructive) {
                                            remove(n) { try await $0.deleteNotification(n.id, archived: true) }
                                        }
                                    } else {
                                        Button(s.archive, systemImage: "archivebox") {
                                            remove(n) { try await $0.archiveNotification(n.id) }
                                        }
                                        .tint(.indigo)
                                    }
                                }
                            }
                    }
                }
                .listStyle(.plain)
                .refreshable { await load() }
            }
        }
        .serverToolbar()
        .toolbar {
            if !model.readOnly && !archived {
                ToolbarItem(placement: .topBarLeading) {
                    Button(s.archiveAll, systemImage: "checkmark.circle") {
                        model.confirm("\(s.archiveAll)?", action: s.archiveAll) {
                            await model.run { try await $0.archiveAll() }
                            await load()
                        }
                    }
                }
            }
        }
        .task(id: "\(model.activeId ?? "")-\(archived)") {
            state = Loadable()
            await load()
        }
    }

    /// Removes the row at once and restores the list if the server refuses.
    private func remove(_ n: UnraidNotification, _ action: @escaping (ServerAPI) async throws -> Void) {
        let s = model.strings
        withAnimation { state.value?.removeAll { $0.id == n.id } }
        Task {
            await model.run(success: archived ? s.delete : s.archive, action)
            await load()
            if let unread = model.unread, !archived {
                model.unread = NotificationCounts(
                    info: n.importance == "INFO" ? max(0, unread.info - 1) : unread.info,
                    warning: n.importance == "WARNING" ? max(0, unread.warning - 1) : unread.warning,
                    alert: n.importance == "ALERT" ? max(0, unread.alert - 1) : unread.alert
                )
            }
        }
    }

    private func load() async {
        guard let api = model.api else { return }
        let archived = archived
        if let result = await Loadable.from({ try await api.notifications(archived: archived) }) {
            state = result
        }
    }
}

private struct NotificationRow: View {
    @Environment(AppModel.self) private var model
    let n: UnraidNotification

    var body: some View {
        let (icon, color): (String, Color) = switch n.importance {
        case "ALERT": ("exclamationmark.octagon.fill", .red)
        case "WARNING": ("exclamationmark.triangle.fill", .orange)
        default: ("info.circle", .accentColor)
        }
        let when = n.timestamp?.formatted(.numeric, time: .shortened, locale: model.locale) ?? ""
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).foregroundStyle(color).font(.title3)
            VStack(alignment: .leading, spacing: 3) {
                Text(n.subject.isEmpty ? n.title : n.subject).font(.body.weight(.medium))
                if !n.description.isEmpty {
                    Text(n.description).font(.subheadline)
                }
                Text("\(n.title) · \(when)").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}
