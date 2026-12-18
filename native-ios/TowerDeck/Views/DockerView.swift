import SwiftUI

private enum DockerFilter: Hashable { case all, running, stopped }

struct DockerView: View {
    @Environment(AppModel.self) private var model
    @State private var state = Loadable<[DockerContainer]>()
    @State private var query = ""
    @State private var filter = DockerFilter.all

    var body: some View {
        let s = model.strings
        LoadView(state: state, reload: load) { all in
            let items = filtered(all)
            List {
                Section {
                    Picker("", selection: $filter) {
                        Text(s.filterAll).tag(DockerFilter.all)
                        Text(s.filterRunning).tag(DockerFilter.running)
                        Text(s.filterStopped).tag(DockerFilter.stopped)
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }
                if items.isEmpty {
                    ContentUnavailableView(s.dockerEmpty, systemImage: "shippingbox")
                        .listRowBackground(Color.clear)
                } else {
                    Section {
                        ForEach(items) { c in
                            NavigationLink(value: c.id) {
                                ContainerRow(c: c) { await load() }
                            }
                        }
                    }
                }
            }
            .refreshable { await load() }
        }
        .searchable(text: $query, prompt: s.search)
        .serverToolbar()
        .toolbar { toolbarActions }
        .navigationDestination(for: String.self) { id in
            ContainerDetailView(id: id)
        }
        .poll(every: .seconds(10), id: model.activeId) { await load() }
    }

    @ToolbarContentBuilder
    private var toolbarActions: some ToolbarContent {
        let s = model.strings
        let updates = state.value?.filter(\.updateAvailable).count ?? 0
        if !model.readOnly {
            ToolbarItemGroup(placement: .topBarLeading) {
                if model.busy.contains(AppModel.updateAllBusyKey) {
                    ProgressView()
                } else if updates > 0 {
                    Button {
                        model.confirm(s.updateAllConfirm, action: s.updateAll) {
                            await model.run(busyKey: AppModel.updateAllBusyKey) { try await $0.updateAllContainers() }
                            await load()
                        }
                    } label: {
                        Label("\(s.updateAll) (\(updates))", systemImage: "arrow.down.circle")
                            .labelStyle(.titleAndIcon)
                    }
                    .tint(.orange)
                }
                if model.busy.contains("check-updates") {
                    ProgressView()
                } else {
                    Button(s.checkForUpdates, systemImage: "arrow.triangle.2.circlepath") {
                        Task {
                            await model.run(busyKey: "check-updates") { try await $0.checkForUpdates() }
                            await load()
                        }
                    }
                }
            }
        }
    }

    private func filtered(_ all: [DockerContainer]) -> [DockerContainer] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return all.filter { c in
            if !q.isEmpty && !c.name.lowercased().contains(q) && !c.image.lowercased().contains(q) { return false }
            switch filter {
            case .all: return true
            case .running: return c.running || c.paused
            case .stopped: return !c.running && !c.paused
            }
        }
    }

    private func load() async {
        guard let api = model.api else { return }
        if let result = await Loadable.from({ try await api.containers() }) { state = result }
    }
}

private struct ContainerRow: View {
    @Environment(AppModel.self) private var model
    let c: DockerContainer
    let reload: () async -> Void

    var body: some View {
        let s = model.strings
        HStack(spacing: 12) {
            ContainerIcon(c: c)
            VStack(alignment: .leading, spacing: 2) {
                Text(c.name).lineLimit(1)
                HStack(spacing: 6) {
                    StatusDot(c.health, size: 8)
                    Text(c.status).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                    if c.updateAvailable {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.footnote).foregroundStyle(.orange)
                            .accessibilityLabel(s.updateAvailable)
                    }
                }
            }
            Spacer(minLength: 0)
            if !model.readOnly {
                if model.isContainerBusy(c.id) {
                    ProgressView()
                } else {
                    Button {
                        if c.running {
                            stopContainer(model, c, then: reload)
                        } else {
                            Task {
                                await model.run(busyKey: AppModel.containerBusyKey(c.id)) {
                                    try await $0.containerAction(c.id, c.paused ? .unpause : .start)
                                }
                                await reload()
                            }
                        }
                    } label: {
                        Image(systemName: c.running ? "stop.circle" : "play.circle")
                            .font(.title2)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(c.running ? s.stop : s.start)
                }
            }
        }
    }
}

@MainActor
func stopContainer(_ model: AppModel, _ c: DockerContainer, then reload: @escaping () async -> Void) {
    let s = model.strings
    model.confirm(s.stopConfirm(c.name), action: s.stop, destructive: true) {
        await model.run(busyKey: AppModel.containerBusyKey(c.id)) { try await $0.containerAction(c.id, .stop) }
        await reload()
    }
}

extension DockerContainer {
    var health: Health { running ? .good : paused ? .warning : .idle }
}

struct ContainerIcon: View {
    let c: DockerContainer
    var size: CGFloat = 40

    var body: some View {
        AsyncImage(url: c.iconUrl.flatMap(URL.init(string:))) { phase in
            if let image = phase.image {
                image.resizable().scaledToFit()
            } else {
                ZStack {
                    Circle().fill(Color.accentColor.opacity(0.15))
                    Text(c.name.prefix(1).uppercased()).font(.headline).foregroundStyle(Color.accentColor)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}
