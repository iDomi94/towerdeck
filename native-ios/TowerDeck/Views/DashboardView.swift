import SwiftUI

struct DashboardView: View {
    @Environment(AppModel.self) private var model
    @State private var state = Loadable<Dashboard>()

    var body: some View {
        LoadView(state: state, reload: load) { d in
            ScrollView {
                DashboardContent(d: d).padding(12)
            }
            .refreshable { await load() }
        }
        .background(Color(.systemGroupedBackground))
        .serverToolbar()
        .poll(every: .seconds(5), id: model.activeId) { await load() }
    }

    private func load() async {
        guard let api = model.api else { return }
        if let result = await Loadable.from({ try await api.dashboard() }) {
            state = result
            if let d = result.value { model.unread = d.unread }
        }
    }
}

private struct DashboardContent: View {
    @Environment(AppModel.self) private var model
    let d: Dashboard

    var body: some View {
        let s = model.strings
        let started = d.arrayState == "STARTED"
        VStack(spacing: 10) {
            Card {
                HStack(spacing: 16) {
                    Image(systemName: "server.rack")
                        .font(.system(size: 34))
                        .foregroundStyle(Color.accentColor)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(d.hostname).font(.title2.weight(.semibold))
                        Text([d.unraidVersion.map { "Unraid \($0)" }, d.cpuBrand].compactMap { $0 }.joined(separator: " · "))
                            .font(.footnote).foregroundStyle(.secondary)
                        if let up = d.uptime {
                            Text("\(s.uptime): \(Format.duration(up))").font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 0)
                }
            }

            HStack(spacing: 10) {
                GaugeCard(label: s.cpu, fraction: d.cpuPercent.map { $0 / 100 },
                          subtitle: d.threads.map { "\($0) Threads" })
                GaugeCard(label: s.memory, fraction: d.memPercent.map { $0 / 100 },
                          subtitle: d.memTotal.map { Format.bytes($0) })
            }

            Button { model.selectedTab = .storage } label: {
                Card {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            StatusDot(started ? .good : .bad)
                            Text(s.array).font(.headline)
                            Spacer()
                            Text(started ? s.arrayStarted : s.arrayStopped).foregroundStyle(.secondary)
                        }
                        UsageBar(fraction: d.arrayFraction)
                        Text(s.used(Format.kib(d.arrayUsedKiB), Format.kib(d.arrayTotalKiB)))
                            .font(.footnote).foregroundStyle(.secondary)
                        ParityLine(p: d.parity)
                    }
                }
            }
            .buttonStyle(.plain)

            HStack(spacing: 10) {
                CountCard(icon: "shippingbox.fill", label: "Docker",
                          text: s.containersSummary(d.containersRunning, d.containersTotal),
                          badge: d.updatesAvailable > 0 ? s.updatesAvailable(d.updatesAvailable) : nil) {
                    model.selectedTab = .docker
                }
                CountCard(icon: "desktopcomputer", label: "VMs",
                          text: s.containersSummary(d.vmsRunning, d.vmsTotal), badge: nil) {
                    model.selectedTab = .vms
                }
            }

            Button { model.selectedTab = .notifications } label: {
                Card {
                    HStack(spacing: 12) {
                        Image(systemName: d.unread.alert > 0 ? "exclamationmark.octagon.fill"
                              : d.unread.warning > 0 ? "exclamationmark.triangle.fill" : "bell")
                            .foregroundStyle(d.unread.alert > 0 ? Color.red : d.unread.warning > 0 ? .orange : .secondary)
                        Text(s.unreadSummary(d.unread.total))
                        Spacer()
                        if d.unread.alert > 0 { Pill(text: "\(d.unread.alert)", color: .red) }
                        if d.unread.warning > 0 { Pill(text: "\(d.unread.warning)", color: .orange) }
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                    }
                }
            }
            .buttonStyle(.plain)
        }
    }
}

struct ParityLine: View {
    @Environment(AppModel.self) private var model
    let p: ParityStatus

    var body: some View {
        let s = model.strings
        Group {
            if p.running && !p.paused {
                VStack(alignment: .leading, spacing: 4) {
                    Text(s.parityRunning(p.progress ?? 0))
                    ProgressView(value: Double(p.progress ?? 0), total: 100)
                }
            } else if p.paused {
                Text(s.parityPaused(p.progress ?? 0))
            } else if let date = p.date {
                let errors = (p.errors ?? 0) > 0 ? " · " + s.parityErrors(p.errors!) : ""
                Text(s.parityLast(date.formatted(.abbreviated, locale: model.locale)) + errors)
            } else {
                Text(s.parityNever)
            }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
    }
}

struct Card<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

private struct GaugeCard: View {
    let label: String
    let fraction: Double?
    let subtitle: String?

    var body: some View {
        Card {
            VStack(spacing: 8) {
                ZStack {
                    Circle().stroke(Color(.tertiarySystemFill), lineWidth: 8)
                    Circle()
                        .trim(from: 0, to: min(max(fraction ?? 0, 0), 1))
                        .stroke((fraction ?? 0) > 0.9 ? Color.red : Color.accentColor,
                                style: StrokeStyle(lineWidth: 8, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(.easeInOut, value: fraction)
                    Text(Format.percent(fraction)).font(.headline.monospacedDigit())
                }
                .frame(width: 84, height: 84)
                Text(label).font(.subheadline.weight(.semibold))
                if let subtitle { Text(subtitle).font(.caption).foregroundStyle(.secondary) }
            }
            .frame(maxWidth: .infinity)
        }
    }
}

private struct CountCard: View {
    let icon: String
    let label: String
    let text: String
    let badge: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Card {
                VStack(alignment: .leading, spacing: 4) {
                    Image(systemName: icon).foregroundStyle(Color.accentColor).font(.title3)
                    Text(label).font(.headline).padding(.top, 4)
                    Text(text).font(.footnote).foregroundStyle(.secondary)
                    if let badge { Text(badge).font(.footnote).foregroundStyle(.orange).padding(.top, 2) }
                    Spacer(minLength: 0)
                }
            }
        }
        .buttonStyle(.plain)
    }
}

private struct Pill: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.caption.bold())
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(color, in: Capsule())
    }
}
