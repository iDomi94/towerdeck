import SwiftUI

struct ContainerDetailView: View {
    @Environment(AppModel.self) private var model
    let id: String

    @State private var containers = Loadable<[DockerContainer]>()
    @State private var tab = 0

    var body: some View {
        let c = containers.value?.first { $0.id == id }
        VStack(spacing: 0) {
            Picker("", selection: $tab) {
                Text("Info").tag(0)
                Text(model.strings.logs).tag(1)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.bottom, 8)

            if let c {
                if tab == 0 { InfoTab(c: c, reload: load) } else { LogsTab(id: c.id) }
            } else {
                LoadView(state: containers, reload: load) { _ in
                    ContentUnavailableView(model.strings.dockerEmpty, systemImage: "questionmark.circle")
                }
            }
        }
        .navigationTitle(c?.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .background(Color(.systemGroupedBackground))
        .poll(every: .seconds(10), id: id) { await load() }
    }

    private func load() async {
        guard let api = model.api else { return }
        if let result = await Loadable.from({ try await api.containers() }) { containers = result }
    }
}

private struct InfoTab: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    let c: DockerContainer
    let reload: () async -> Void

    var body: some View {
        let s = model.strings
        List {
            Section {
                HStack(spacing: 16) {
                    ContainerIcon(c: c, size: 56)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(c.name).font(.title3.weight(.semibold))
                        HStack(spacing: 6) {
                            StatusDot(c.health)
                            Text(c.status).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.vertical, 4)

                if !model.readOnly {
                    if model.isContainerBusy(c.id) {
                        ProgressView().frame(maxWidth: .infinity).padding(.vertical, 8)
                    } else {
                        actionButtons
                    }
                }
                if let web = c.webUiUrl.flatMap(URL.init(string:)), c.running {
                    Button(s.openWebUi, systemImage: "arrow.up.forward.app") { openURL(web) }
                }
            }

            Section {
                LabeledContent(s.image) {
                    Text(c.image).textSelection(.enabled).multilineTextAlignment(.trailing)
                }
                .contextMenu {
                    Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = c.image }
                }
                LabeledContent(s.autostart) {
                    Image(systemName: c.autoStart ? "checkmark.circle.fill" : "xmark.circle")
                        .foregroundStyle(c.autoStart ? Color.green : .secondary)
                }
                if c.updateAvailable {
                    LabeledContent(s.updateAvailable) {
                        Image(systemName: "arrow.up.circle.fill").foregroundStyle(.orange)
                    }
                }
                if !c.ports.isEmpty {
                    LabeledContent(s.ports) {
                        Text(orderedUnique(c.ports.map(\.description)).joined(separator: "\n"))
                            .multilineTextAlignment(.trailing)
                    }
                }
            }
        }
        .refreshable { await reload() }
    }

    @ViewBuilder
    private var actionButtons: some View {
        let s = model.strings
        let key = AppModel.containerBusyKey(c.id)
        HStack(spacing: 8) {
            if !c.running && !c.paused {
                tile(s.start, "play.fill", prominent: true) { try await $0.containerAction(c.id, .start) }
            }
            if c.paused {
                tile(s.resume, "play.fill", prominent: true) { try await $0.containerAction(c.id, .unpause) }
            }
            if c.running {
                ActionTile(title: s.stop, icon: "stop.fill", tint: .red) { stopContainer(model, c, then: reload) }
                tile(s.restart, "arrow.clockwise") { try await $0.containerAction(c.id, .restart) }
                tile(s.pause, "pause.fill") { try await $0.containerAction(c.id, .pause) }
            }
        }
        .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
        if c.updateAvailable {
            Button {
                Task {
                    await model.run(busyKey: key) { try await $0.updateContainer(c.id) }
                    await reload()
                }
            } label: {
                Label(s.update, systemImage: "arrow.down.circle.fill")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
            }
            .buttonStyle(.borderedProminent)
            .tint(.orange)
            .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
        }
    }

    private func tile(_ title: String, _ icon: String, prominent: Bool = false,
                      _ action: @escaping (ServerAPI) async throws -> Void) -> some View {
        ActionTile(title: title, icon: icon, prominent: prominent) {
            Task {
                await model.run(busyKey: AppModel.containerBusyKey(c.id), action)
                await reload()
            }
        }
    }

    private func orderedUnique(_ items: [String]) -> [String] {
        var seen = Set<String>()
        return items.filter { seen.insert($0).inserted }
    }
}

/// Equal-width button with the icon above a one-line title.
private struct ActionTile: View {
    let title: String
    let icon: String
    var prominent = false
    var tint: Color = .accentColor
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: icon).font(.title3)
                Text(title).font(.caption.weight(.medium)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .foregroundStyle(prominent ? Color.white : tint)
            .background(prominent ? tint : tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.borderless)
    }
}

private struct LogsTab: View {
    @Environment(AppModel.self) private var model
    let id: String
    @State private var state = Loadable<[LogLine]>()

    var body: some View {
        LoadView(state: state, reload: load) { lines in
            if lines.isEmpty {
                ContentUnavailableView(model.strings.logsEmpty, systemImage: "text.alignleft")
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(lines) { line in
                                (Text(line.timestamp.map { $0.formatted(.dateTime.hour().minute().second().locale(model.locale)) + "  " } ?? "")
                                    .foregroundColor(.secondary)
                                 + Text(line.message))
                                    .font(.system(size: 12, design: .monospaced))
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .id(line.id)
                            }
                        }
                        .padding(12)
                    }
                    // Newest at the bottom, start scrolled to the end.
                    .onAppear { proxy.scrollTo(lines.last?.id, anchor: .bottom) }
                    .refreshable { await load() }
                }
            }
        }
        .task(id: id) { await load() }
    }

    private func load() async {
        guard let api = model.api else { return }
        if let result = await Loadable.from({ try await api.containerLogs(id, tail: 300) }) { state = result }
    }
}
