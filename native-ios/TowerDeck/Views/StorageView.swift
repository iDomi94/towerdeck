import SwiftUI

struct StorageView: View {
    @Environment(AppModel.self) private var model
    @State private var state = Loadable<StorageInfo>()

    var body: some View {
        let s = model.strings
        LoadView(state: state, reload: load) { info in
            List {
                Section { ArraySection(info: info, reload: load) }
                if !info.parities.isEmpty {
                    Section(s.parityDisks) { ForEach(info.parities) { DiskRow(d: $0) } }
                }
                if !info.disks.isEmpty {
                    Section(s.dataDisks) { ForEach(info.disks) { DiskRow(d: $0) } }
                }
                if !info.caches.isEmpty {
                    Section(s.cachePools) { ForEach(info.caches) { DiskRow(d: $0) } }
                }
                if !info.shares.isEmpty {
                    Section(s.shares) {
                        ForEach(info.shares) { share in
                            HStack {
                                Image(systemName: "folder").foregroundStyle(Color.accentColor)
                                VStack(alignment: .leading) {
                                    Text(share.name)
                                    if let comment = share.comment {
                                        Text(comment).font(.footnote).foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                VStack(alignment: .trailing) {
                                    Text(Format.kib(share.usedKiB))
                                    Text(s.free(Format.kib(share.freeKiB))).foregroundStyle(.secondary)
                                }
                                .font(.footnote)
                            }
                        }
                    }
                }
            }
            .refreshable { await load() }
        }
        .serverToolbar()
        .poll(every: .seconds(15), id: model.activeId) { await load() }
    }

    private func load() async {
        guard let api = model.api else { return }
        if let result = await Loadable.from({ try await api.storage() }) { state = result }
    }
}

private struct ArraySection: View {
    @Environment(AppModel.self) private var model
    let info: StorageInfo
    let reload: () async -> Void
    @State private var askParity = false
    @State private var correcting = false

    var body: some View {
        let s = model.strings
        let p = info.parity
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                StatusDot(info.started ? .good : .bad)
                Text(s.array).font(.headline)
                Spacer()
                Text(info.started ? s.arrayStarted : s.arrayStopped).foregroundStyle(.secondary)
            }
            UsageBar(fraction: info.usedFraction)
            Text(s.used(Format.kib(info.usedKiB), Format.kib(info.totalKiB)))
                .font(.footnote).foregroundStyle(.secondary)
            Divider().padding(.vertical, 4)
            Text(s.parityCheck).font(.subheadline.weight(.semibold))
            if p.active {
                Text(p.paused ? s.parityPaused(p.progress ?? 0) : s.parityRunning(p.progress ?? 0))
                ProgressView(value: Double(p.progress ?? 0), total: 100)
                if let speed = p.speed { Text(speed).font(.footnote).foregroundStyle(.secondary) }
            } else {
                ParityLine(p: p)
            }
        }
        .padding(.vertical, 4)

        if !model.readOnly {
            if !p.active && info.started {
                Button(s.parityStart, systemImage: "checkmark.shield") { askParity = true }
                    .sheet(isPresented: $askParity) { parityStartSheet }
            }
            if p.running && !p.paused { parityButton(s.pause, "pause.fill", .pause) }
            if p.paused { parityButton(s.resume, "play.fill", .resume) }
            if p.active { parityButton(s.parityCancel, "xmark.circle", .cancel) }
            if !p.active {
                Button(info.started ? s.stopArray : s.startArray,
                       systemImage: info.started ? "stop.circle" : "play.circle",
                       role: info.started ? .destructive : nil) {
                    model.confirm(info.started ? s.stopArrayConfirm : s.startArrayConfirm,
                                  action: info.started ? s.stopArray : s.startArray,
                                  destructive: info.started) {
                        let start = !info.started
                        await model.run { try await $0.setArrayState(start: start) }
                        await reload()
                    }
                }
            }
        }
    }

    private func parityButton(_ title: String, _ icon: String, _ action: ParityAction) -> some View {
        Button(title, systemImage: icon) {
            Task {
                await model.run { try await $0.parityCheck(action, correct: false) }
                await reload()
            }
        }
    }

    private var parityStartSheet: some View {
        let s = model.strings
        return NavigationStack {
            Form {
                Toggle(s.parityStartCorrecting, isOn: $correcting)
            }
            .navigationTitle(s.parityCheck)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(s.cancel) { askParity = false } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(s.parityStart) {
                        askParity = false
                        let correct = correcting
                        Task {
                            await model.run { try await $0.parityCheck(.start, correct: correct) }
                            await reload()
                        }
                    }
                }
            }
        }
        .presentationDetents([.height(200)])
    }
}

private struct DiskRow: View {
    @Environment(AppModel.self) private var model
    let d: ArrayDisk

    var body: some View {
        let s = model.strings
        let hot = (d.temp ?? 0) >= 50
        let health: Health = !d.healthy || (d.errors ?? 0) > 0 ? .bad : d.spinning == false ? .idle : .good
        let details = [
            d.device,
            d.fsType,
            Format.kib(d.fsSizeKiB ?? d.sizeKiB),
            d.spinning == false ? s.spunDown : nil,
            (d.errors ?? 0) > 0 ? s.diskErrors(d.errors!) : nil,
            !d.healthy ? d.status?.replacingOccurrences(of: "DISK_", with: "") : nil,
        ].compactMap { $0 }.joined(separator: " · ")

        HStack(spacing: 12) {
            VStack(spacing: 4) {
                Image(systemName: d.type == "CACHE" ? "memorychip" : "internaldrive")
                    .foregroundStyle(.secondary)
                StatusDot(health, size: 8)
            }
            .frame(width: 28)
            VStack(alignment: .leading, spacing: 4) {
                Text(d.name)
                Text(details).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                if let used = d.usedFraction { UsageBar(fraction: used, height: 5) }
            }
            if let temp = d.temp {
                Spacer()
                Text("\(temp) °C")
                    .font(.subheadline.monospacedDigit().weight(hot ? .bold : .regular))
                    .foregroundStyle(hot ? Color.red : .primary)
            }
        }
    }
}
