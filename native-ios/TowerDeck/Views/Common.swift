import SwiftUI

/// Result of the latest fetch. Data stays visible while a background poll runs.
struct Loadable<T> {
    var value: T?
    var error: Error?

    /// Runs `op`; returns nil if the task was cancelled (tab switched away),
    /// so the caller keeps what it had.
    static func from(_ op: () async throws -> T) async -> Loadable<T>? {
        do {
            return Loadable(value: try await op())
        } catch {
            if Task.isCancelled || error is CancellationError { return nil }
            return Loadable(value: nil, error: error)
        }
    }
}

/// Loading / error / content with pull-to-refresh.
struct LoadView<T, Content: View>: View {
    @Environment(AppModel.self) private var model
    let state: Loadable<T>
    let reload: () async -> Void
    @ViewBuilder let content: (T) -> Content

    var body: some View {
        if let error = state.error {
            ScrollView {
                ContentUnavailableView {
                    Label(model.strings.errorLoading, systemImage: "icloud.slash")
                } description: {
                    Text(model.describe(error))
                } actions: {
                    Button(model.strings.retry) { Task { await reload() } }
                        .buttonStyle(.bordered)
                }
                .padding(.top, 60)
            }
            .refreshable { await reload() }
        } else if let value = state.value {
            content(value)
        } else {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

extension View {
    /// Runs `action` now and then every `interval` while the view is visible.
    func poll(every interval: Duration, id: some Equatable, _ action: @escaping () async -> Void) -> some View {
        task(id: id) {
            while !Task.isCancelled {
                await action()
                try? await Task.sleep(for: interval)
            }
        }
    }
}

struct UsageBar: View {
    let fraction: Double?
    var height: CGFloat = 8

    var body: some View {
        let f = min(max(fraction ?? 0, 0), 1)
        let color: Color = f > 0.9 ? .red : f > 0.75 ? .orange : .accentColor
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color(.tertiarySystemFill))
                Capsule().fill(color).frame(width: geo.size.width * f)
            }
        }
        .frame(height: height)
        .accessibilityValue(Format.percent(fraction))
    }
}

enum Health { case good, warning, bad, idle }

struct StatusDot: View {
    let health: Health
    var size: CGFloat = 10

    init(_ health: Health, size: CGFloat = 10) {
        self.health = health
        self.size = size
    }

    private var color: Color {
        switch health {
        case .good: .green
        case .warning: .orange
        case .bad: .red
        case .idle: .secondary.opacity(0.5)
        }
    }

    var body: some View {
        Circle().fill(color).frame(width: size, height: size)
    }
}

/// Bottom toast for action results. "Working…" stays until the result replaces it.
struct ToastOverlay: ViewModifier {
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        content.overlay(alignment: .bottom) {
            if let text = model.toast {
                Text(text)
                    .font(.subheadline)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.regularMaterial, in: Capsule())
                    .shadow(radius: 4, y: 2)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 70)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .onTapGesture { model.toast = nil }
                    .task(id: text) {
                        guard text != model.strings.actionRunning else { return }
                        try? await Task.sleep(for: .seconds(3))
                        if model.toast == text { withAnimation { model.toast = nil } }
                    }
            }
        }
        .animation(.default, value: model.toast)
    }
}

/// A pending confirmation, shown as an alert by the root view.
struct Confirmation: Identifiable {
    let id = UUID()
    var message: String
    var action: String
    var destructive = false
    var perform: () async -> Void
}

extension Color {
    static let unraidOrange = Color(red: 0xF1 / 255, green: 0x5A / 255, blue: 0x2C / 255)
}

extension Date {
    func formatted(_ style: Date.FormatStyle.DateStyle, time: Date.FormatStyle.TimeStyle = .omitted,
                   locale: Locale) -> String {
        formatted(Date.FormatStyle(date: style, time: time).locale(locale))
    }
}
