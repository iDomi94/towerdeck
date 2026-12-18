import SwiftUI

struct VmsView: View {
    @Environment(AppModel.self) private var model
    @State private var state = Loadable<[VirtualMachine]>()

    var body: some View {
        LoadView(state: state, reload: load) { vms in
            List {
                if vms.isEmpty {
                    ContentUnavailableView(model.strings.vmsEmpty, systemImage: "desktopcomputer")
                        .listRowBackground(Color.clear)
                }
                ForEach(vms) { vm in VmRow(vm: vm, reload: load) }
            }
            .refreshable { await load() }
        }
        .serverToolbar()
        .poll(every: .seconds(10), id: model.activeId) { await load() }
    }

    private func load() async {
        guard let api = model.api else { return }
        if let result = await Loadable.from({ try await api.vms() }) { state = result }
    }
}

private struct VmRow: View {
    @Environment(AppModel.self) private var model
    let vm: VirtualMachine
    let reload: () async -> Void

    var body: some View {
        let s = model.strings
        HStack(spacing: 12) {
            Image(systemName: vm.running ? "desktopcomputer" : "desktopcomputer.trianglebadge.exclamationmark")
                .font(.title3)
                .foregroundStyle(vm.running ? Color.accentColor : .secondary)
                .frame(width: 40, height: 40)
                .background(Color.accentColor.opacity(0.12), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(vm.name)
                HStack(spacing: 6) {
                    StatusDot(vm.running ? .good : vm.paused ? .warning : .idle, size: 8)
                    Text(vm.state.lowercased()).font(.footnote).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if !model.readOnly {
                Menu {
                    if !vm.running && !vm.paused { button(s.start, "play.fill", .start) }
                    if vm.paused { button(s.resume, "play.fill", .resume) }
                    if vm.running {
                        Button(s.stop, systemImage: "stop.fill") {
                            model.confirm(s.stopConfirm(vm.name), action: s.stop) { await act(.stop) }
                        }
                        button(s.reboot, "arrow.clockwise", .reboot)
                        button(s.pause, "pause.fill", .pause)
                    }
                    if vm.running || vm.paused {
                        Button(s.forceStop, systemImage: "power", role: .destructive) {
                            model.confirm(s.forceStopConfirm(vm.name), action: s.forceStop, destructive: true) {
                                await act(.forceStop)
                            }
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle").font(.title3)
                }
            }
        }
    }

    private func button(_ title: String, _ icon: String, _ action: VmAction) -> some View {
        Button(title, systemImage: icon) { Task { await act(action) } }
    }

    private func act(_ action: VmAction) async {
        await model.run { try await $0.vmAction(vm.id, action) }
        await reload()
    }
}
