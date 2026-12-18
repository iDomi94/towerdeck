import Foundation

let demoServerId = "demo"

/// Offline stand-in for `UnraidAPI` with realistic sample data. Used for
/// App Store review (reviewers have no Unraid server) and screenshots.
/// Actions mutate the in-memory state so the UI reacts as it would for real.
@MainActor
final class DemoAPI: ServerAPI {
    // (id, name, image, autostart, port)
    private static let containerSeeds: [(String, String, String, Bool, Int)] = [
        ("c1", "plex", "plexinc/pms-docker", true, 32400),
        ("c2", "jellyfin", "jellyfin/jellyfin", true, 8096),
        ("c3", "nextcloud", "lscr.io/linuxserver/nextcloud", true, 443),
        ("c4", "homeassistant", "ghcr.io/home-assistant/home-assistant", true, 8123),
        ("c5", "vaultwarden", "vaultwarden/server", true, 4743),
        ("c6", "immich", "ghcr.io/immich-app/immich-server", true, 2283),
        ("c7", "paperless-ngx", "ghcr.io/paperless-ngx/paperless-ngx", true, 8000),
        ("c8", "syncthing", "lscr.io/linuxserver/syncthing", false, 8384),
        ("c9", "speedtest-tracker", "lscr.io/linuxserver/speedtest-tracker", false, 8765),
    ]

    private let boot = Date().addingTimeInterval(-(12 * 86400 + 7 * 3600))
    private var containerState: [String: String]
    private var updates: Set<String> = ["jellyfin", "nextcloud", "homeassistant"]
    private var vmState = ["vm-ha": "RUNNING", "vm-win": "SHUTOFF"]
    private var arrayStarted = true
    private var parityProgress: Int?
    private var unread: [UnraidNotification]
    private var archive: [UnraidNotification] = []

    /// Set to 0 in tests to skip the simulated latency.
    var latencyScale = 1.0

    init() {
        containerState = Dictionary(uniqueKeysWithValues: Self.containerSeeds.map { ($0.0, $0.3 ? "RUNNING" : "EXITED") })
        let now = Date()
        unread = [
            UnraidNotification(id: "n1", title: "Unraid Status", subject: "Docker updates available",
                               description: "3 container updates are available.", importance: "WARNING",
                               timestamp: now.addingTimeInterval(-2 * 3600)),
            UnraidNotification(id: "n2", title: "Unraid Status", subject: "Backup Notification",
                               description: "Appdata backup finished successfully.", importance: "INFO",
                               timestamp: now.addingTimeInterval(-9 * 3600)),
            UnraidNotification(id: "n3", title: "Unraid Parity check", subject: "Parity check finished (0 errors)",
                               description: "Duration: 19 hours, 42 minutes. Average speed: 169.3 MB/s",
                               importance: "INFO", timestamp: now.addingTimeInterval(-4 * 86400)),
        ]
    }

    private func delay(_ seconds: Double? = nil) async {
        let s = (seconds ?? Double.random(in: 0.15...0.4)) * latencyScale
        if s > 0 { try? await Task.sleep(for: .seconds(s)) }
    }

    private var parity: ParityStatus {
        guard let parityProgress else {
            return ParityStatus(status: "COMPLETED", errors: 0, date: Date().addingTimeInterval(-4 * 86400))
        }
        return ParityStatus(status: "RUNNING", progress: parityProgress, running: true, speed: "182.4 MB/s")
    }

    func probe() async throws -> Probe {
        await delay()
        return Probe(hostname: "Demo-Tower", roles: ["ADMIN"], version: "7.3.1")
    }

    func dashboard() async throws -> Dashboard {
        if let p = parityProgress { parityProgress = min(99, p + 1) }
        await delay()
        let warnings = unread.filter { $0.importance == "WARNING" }.count
        return Dashboard(
            hostname: "Demo-Tower", unraidVersion: "7.3.1", apiVersion: "4.37.4",
            cpuBrand: "AMD Ryzen 7 5700G", threads: 16, bootTime: boot,
            cpuPercent: 8 + Double.random(in: 0..<20), memPercent: 41 + Double.random(in: 0..<4),
            memTotal: 64_000_000_000, memAvailable: 36_000_000_000,
            arrayState: arrayStarted ? "STARTED" : "STOPPED",
            arrayUsedKiB: 31_250_000_000, arrayTotalKiB: 46_875_000_000,
            parity: parity,
            unread: NotificationCounts(info: unread.count - warnings, warning: warnings),
            containersRunning: containerState.values.filter { $0 == "RUNNING" }.count,
            containersTotal: Self.containerSeeds.count,
            updatesAvailable: updates.count,
            vmsRunning: vmState.values.filter { $0 == "RUNNING" }.count,
            vmsTotal: vmState.count,
            roles: ["ADMIN"]
        )
    }

    func containers() async throws -> [DockerContainer] {
        await delay()
        return Self.containerSeeds.map { c in
            let state = containerState[c.0]!
            return DockerContainer(
                id: c.0, name: c.1, image: c.2, state: state,
                status: state == "RUNNING" ? "Up 12 days (healthy)"
                    : state == "PAUSED" ? "Up 12 days (Paused)" : "Exited (0) 3 days ago",
                autoStart: c.3, updateAvailable: updates.contains(c.1),
                webUiUrl: "http://demo.invalid:\(c.4)",
                ports: [ContainerPort(privatePort: c.4, publicPort: c.4, type: "TCP")]
            )
        }.sorted { $0.name < $1.name }
    }

    func containerLogs(_ id: String, tail: Int) async throws -> [LogLine] {
        await delay()
        let now = Date()
        return (1...30).reversed().map { i in
            LogLine(timestamp: now.addingTimeInterval(-Double(i * 180)),
                    message: i % 2 == 0 ? "[INFO] Health check OK" : "[INFO] GET /api/status 200 (\(4 + i % 7) ms)")
        }
    }

    func vms() async throws -> [VirtualMachine] {
        await delay()
        return [
            VirtualMachine(id: "vm-ha", name: "HomeAssistant OS", state: vmState["vm-ha"]!),
            VirtualMachine(id: "vm-win", name: "Windows 11", state: vmState["vm-win"]!),
        ]
    }

    func storage() async throws -> StorageInfo {
        func disk(_ name: String, _ type: String, _ sizeTb: Int, _ used: Double, _ temp: Int,
                  spinning: Bool = true, device: String) -> ArrayDisk {
            let kib = sizeTb * 976_562_500
            let parity = type == "PARITY"
            return ArrayDisk(
                id: name, name: name, type: type, device: device, sizeKiB: kib,
                fsSizeKiB: parity ? nil : kib,
                fsUsedKiB: parity ? nil : Int((Double(kib) * used).rounded()),
                status: "DISK_OK", temp: spinning ? temp : nil, spinning: spinning, errors: 0,
                fsType: parity ? nil : (type == "CACHE" ? "zfs" : "xfs")
            )
        }
        await delay()
        return StorageInfo(
            state: arrayStarted ? "STARTED" : "STOPPED",
            parities: [disk("parity", "PARITY", 16, 0, 38, device: "sdb")],
            disks: [
                disk("disk1", "DATA", 16, 0.82, 36, device: "sdc"),
                disk("disk2", "DATA", 16, 0.74, 35, device: "sdd"),
                disk("disk3", "DATA", 16, 0.41, 0, spinning: false, device: "sde"),
            ],
            caches: [disk("cache", "CACHE", 2, 0.37, 44, device: "nvme0n1")],
            parity: parity,
            shares: [
                Share(name: "appdata", usedKiB: 180_000_000, freeKiB: 1_100_000_000),
                Share(name: "media", usedKiB: 24_000_000_000, freeKiB: 15_600_000_000, comment: "Movies & TV"),
                Share(name: "photos", usedKiB: 2_100_000_000, freeKiB: 15_600_000_000),
                Share(name: "backup", usedKiB: 4_800_000_000, freeKiB: 15_600_000_000),
            ],
            usedKiB: 31_250_000_000, totalKiB: 46_875_000_000
        )
    }

    func notifications(archived: Bool) async throws -> [UnraidNotification] {
        await delay()
        return archived ? archive : unread
    }

    func containerAction(_ id: String, _ action: ContainerAction) async throws {
        containerState[id] = switch action {
        case .stop: "EXITED"
        case .pause: "PAUSED"
        default: "RUNNING"
        }
        await delay()
    }

    func updateContainer(_ id: String) async throws {
        if let seed = Self.containerSeeds.first(where: { $0.0 == id }) { updates.remove(seed.1) }
        await delay(1)
    }

    func updateAllContainers() async throws {
        updates.removeAll()
        await delay(2)
    }

    func checkForUpdates() async throws { await delay(2) }

    func vmAction(_ id: String, _ action: VmAction) async throws {
        vmState[id] = switch action {
        case .stop, .forceStop: "SHUTOFF"
        case .pause: "PAUSED"
        default: "RUNNING"
        }
        await delay()
    }

    func setArrayState(start: Bool) async throws {
        arrayStarted = start
        if !start {
            for id in containerState.keys { containerState[id] = "EXITED" }
            for id in vmState.keys { vmState[id] = "SHUTOFF" }
        }
        await delay(1)
    }

    func parityCheck(_ action: ParityAction, correct: Bool) async throws {
        switch action {
        case .start: parityProgress = 0
        case .cancel: parityProgress = nil
        default: break
        }
        await delay()
    }

    func archiveNotification(_ id: String) async throws {
        if let i = unread.firstIndex(where: { $0.id == id }) { archive.insert(unread.remove(at: i), at: 0) }
        await delay()
    }

    func archiveAll() async throws {
        archive.insert(contentsOf: unread, at: 0)
        unread.removeAll()
        await delay()
    }

    func deleteNotification(_ id: String, archived: Bool) async throws {
        if archived { archive.removeAll { $0.id == id } } else { unread.removeAll { $0.id == id } }
        await delay()
    }
}
