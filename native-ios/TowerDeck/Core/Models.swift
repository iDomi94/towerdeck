import Foundation

// MARK: - Dashboard

struct NotificationCounts: Equatable {
    var info = 0
    var warning = 0
    var alert = 0

    init(info: Int = 0, warning: Int = 0, alert: Int = 0) {
        self.info = info
        self.warning = warning
        self.alert = alert
    }

    init(json j: JSON) {
        info = J.int(j["info"]) ?? 0
        warning = J.int(j["warning"]) ?? 0
        alert = J.int(j["alert"]) ?? 0
    }

    var total: Int { info + warning + alert }
}

struct ParityStatus: Equatable {
    var status: String
    var progress: Int?
    var running = false
    var paused = false
    var correcting = false
    var errors: Int?
    var date: Date?
    var duration: Int?
    var speed: String?

    init(status: String, progress: Int? = nil, running: Bool = false, paused: Bool = false,
         correcting: Bool = false, errors: Int? = nil, date: Date? = nil, duration: Int? = nil,
         speed: String? = nil) {
        self.status = status
        self.progress = progress
        self.running = running
        self.paused = paused
        self.correcting = correcting
        self.errors = errors
        self.date = date
        self.duration = duration
        self.speed = speed
    }

    init(json j: JSON) {
        let status = J.string(j["status"]) ?? "NEVER_RUN"
        self.status = status
        progress = J.int(j["progress"])
        running = J.bool(j["running"]) == true || status == "RUNNING"
        paused = J.bool(j["paused"]) == true || status == "PAUSED"
        correcting = J.bool(j["correcting"]) == true
        errors = J.int(j["errors"])
        date = J.date(j["date"])
        duration = J.int(j["duration"])
        speed = J.string(j["speed"])
    }

    var active: Bool { running || paused }
}

struct Dashboard: Equatable {
    var hostname: String
    var unraidVersion: String?
    var apiVersion: String?
    var cpuBrand: String?
    var threads: Int?
    var bootTime: Date?
    var cpuPercent: Double?
    var memPercent: Double?
    var memTotal: Int?
    var memAvailable: Int?
    var arrayState: String
    var arrayUsedKiB: Int?
    var arrayTotalKiB: Int?
    var parity: ParityStatus
    var unread: NotificationCounts
    var containersRunning: Int
    var containersTotal: Int
    var updatesAvailable: Int
    var vmsRunning: Int
    var vmsTotal: Int
    var roles: [String]

    init(hostname: String, unraidVersion: String?, apiVersion: String?, cpuBrand: String?,
         threads: Int?, bootTime: Date?, cpuPercent: Double?, memPercent: Double?, memTotal: Int?,
         memAvailable: Int?, arrayState: String, arrayUsedKiB: Int?, arrayTotalKiB: Int?,
         parity: ParityStatus, unread: NotificationCounts, containersRunning: Int,
         containersTotal: Int, updatesAvailable: Int, vmsRunning: Int, vmsTotal: Int,
         roles: [String]) {
        self.hostname = hostname
        self.unraidVersion = unraidVersion
        self.apiVersion = apiVersion
        self.cpuBrand = cpuBrand
        self.threads = threads
        self.bootTime = bootTime
        self.cpuPercent = cpuPercent
        self.memPercent = memPercent
        self.memTotal = memTotal
        self.memAvailable = memAvailable
        self.arrayState = arrayState
        self.arrayUsedKiB = arrayUsedKiB
        self.arrayTotalKiB = arrayTotalKiB
        self.parity = parity
        self.unread = unread
        self.containersRunning = containersRunning
        self.containersTotal = containersTotal
        self.updatesAvailable = updatesAvailable
        self.vmsRunning = vmsRunning
        self.vmsTotal = vmsTotal
        self.roles = roles
    }

    init(json d: JSON) {
        let info = J.map(d["info"])
        let os = J.map(info["os"])
        let cpu = J.map(info["cpu"])
        let core = J.map(J.map(info["versions"])["core"])
        let metrics = J.map(d["metrics"])
        let mem = J.map(metrics["memory"])
        let array = J.map(d["array"])
        let kb = J.map(J.map(array["capacity"])["kilobytes"])
        let containers = J.list(J.map(d["docker"])["containers"])
        let vms = J.list(J.map(d["vms"])["domains"])
        self.init(
            hostname: J.string(os["hostname"]) ?? "Unraid",
            unraidVersion: J.string(core["unraid"]),
            apiVersion: J.string(core["api"]),
            cpuBrand: J.string(cpu["brand"]),
            threads: J.int(cpu["threads"]),
            bootTime: J.date(os["uptime"]),
            cpuPercent: J.double(J.map(metrics["cpu"])["percentTotal"]),
            memPercent: J.double(mem["percentTotal"]),
            memTotal: J.int(mem["total"]),
            memAvailable: J.int(mem["available"]),
            arrayState: J.string(array["state"]) ?? "UNKNOWN",
            arrayUsedKiB: J.int(kb["used"]),
            arrayTotalKiB: J.int(kb["total"]),
            parity: ParityStatus(json: J.map(array["parityCheckStatus"])),
            unread: NotificationCounts(json: J.map(J.map(J.map(d["notifications"])["overview"])["unread"])),
            containersRunning: containers.filter { J.string($0["state"]) == "RUNNING" }.count,
            containersTotal: containers.count,
            updatesAvailable: containers.filter { J.bool($0["isUpdateAvailable"]) == true }.count,
            vmsRunning: vms.filter { J.string($0["state"]) == "RUNNING" }.count,
            vmsTotal: vms.count,
            roles: (J.map(d["me"])["roles"] as? [Any])?.compactMap(J.string) ?? []
        )
    }

    var uptime: TimeInterval? { bootTime.map { Date().timeIntervalSince($0) } }

    var arrayFraction: Double? {
        guard let used = arrayUsedKiB, let total = arrayTotalKiB, total > 0 else { return nil }
        return Double(used) / Double(total)
    }
}

// MARK: - Docker

struct ContainerPort: Equatable, Hashable {
    var privatePort: Int?
    var publicPort: Int?
    var type: String

    init(privatePort: Int?, publicPort: Int?, type: String) {
        self.privatePort = privatePort
        self.publicPort = publicPort
        self.type = type
    }

    init(json j: JSON) {
        privatePort = J.int(j["privatePort"])
        publicPort = J.int(j["publicPort"])
        type = J.string(j["type"]) ?? "TCP"
    }

    var description: String {
        let priv = privatePort.map(String.init) ?? "null"
        guard let publicPort else { return "\(priv)/\(type)" }
        return "\(publicPort) → \(priv)/\(type)"
    }
}

struct DockerContainer: Equatable, Identifiable {
    var id: String
    var name: String
    var image: String
    var state: String
    var status: String
    var autoStart: Bool
    var updateAvailable: Bool
    var webUiUrl: String?
    var iconUrl: String?
    var ports: [ContainerPort] = []
    var projectUrl: String?
    var supportUrl: String?

    init(id: String, name: String, image: String, state: String, status: String, autoStart: Bool,
         updateAvailable: Bool, webUiUrl: String? = nil, iconUrl: String? = nil,
         ports: [ContainerPort] = [], projectUrl: String? = nil, supportUrl: String? = nil) {
        self.id = id
        self.name = name
        self.image = image
        self.state = state
        self.status = status
        self.autoStart = autoStart
        self.updateAvailable = updateAvailable
        self.webUiUrl = webUiUrl
        self.iconUrl = iconUrl
        self.ports = ports
        self.projectUrl = projectUrl
        self.supportUrl = supportUrl
    }

    init(json j: JSON) {
        let id = J.string(j["id"]) ?? ""
        let names = (j["names"] as? [Any])?.compactMap(J.string) ?? []
        let raw = names.first ?? id
        self.init(
            id: id,
            name: raw.hasPrefix("/") ? String(raw.dropFirst()) : raw,
            image: J.string(j["image"]) ?? "",
            state: J.string(j["state"]) ?? "EXITED",
            status: J.string(j["status"]) ?? "",
            autoStart: J.bool(j["autoStart"]) == true,
            updateAvailable: J.bool(j["isUpdateAvailable"]) == true,
            webUiUrl: J.nonEmpty(j["webUiUrl"]),
            iconUrl: J.nonEmpty(j["iconUrl"]),
            ports: J.list(j["ports"]).map(ContainerPort.init(json:)),
            projectUrl: J.nonEmpty(j["projectUrl"]),
            supportUrl: J.nonEmpty(j["supportUrl"])
        )
    }

    var running: Bool { state == "RUNNING" }
    var paused: Bool { state == "PAUSED" }
}

struct LogLine: Equatable, Identifiable {
    let id = UUID()
    var timestamp: Date?
    var message: String

    init(timestamp: Date?, message: String) {
        self.timestamp = timestamp
        self.message = message
    }

    init(json j: JSON) {
        self.init(timestamp: J.date(j["timestamp"]), message: J.string(j["message"]) ?? "")
    }

    static func == (a: LogLine, b: LogLine) -> Bool { a.timestamp == b.timestamp && a.message == b.message }
}

// MARK: - VMs

struct VirtualMachine: Equatable, Identifiable {
    var id: String
    var name: String
    var state: String

    init(id: String, name: String, state: String) {
        self.id = id
        self.name = name
        self.state = state
    }

    init(json j: JSON) {
        let id = J.string(j["id"]) ?? ""
        self.init(id: id, name: J.string(j["name"]) ?? id, state: J.string(j["state"]) ?? "NOSTATE")
    }

    var running: Bool { state == "RUNNING" || state == "IDLE" }
    var paused: Bool { state == "PAUSED" || state == "PMSUSPENDED" }
}

// MARK: - Storage

struct ArrayDisk: Equatable, Identifiable {
    var id: String
    var name: String
    var type: String
    var device: String?
    var sizeKiB: Int?
    var fsSizeKiB: Int?
    var fsUsedKiB: Int?
    var status: String?
    var temp: Int?
    var spinning: Bool?
    var errors: Int?
    var fsType: String?

    init(id: String, name: String, type: String, device: String? = nil, sizeKiB: Int? = nil,
         fsSizeKiB: Int? = nil, fsUsedKiB: Int? = nil, status: String? = nil, temp: Int? = nil,
         spinning: Bool? = nil, errors: Int? = nil, fsType: String? = nil) {
        self.id = id
        self.name = name
        self.type = type
        self.device = device
        self.sizeKiB = sizeKiB
        self.fsSizeKiB = fsSizeKiB
        self.fsUsedKiB = fsUsedKiB
        self.status = status
        self.temp = temp
        self.spinning = spinning
        self.errors = errors
        self.fsType = fsType
    }

    init(json j: JSON) {
        let name = J.string(j["name"]) ?? "?"
        self.init(
            id: J.string(j["id"]) ?? name,
            name: name,
            type: J.string(j["type"]) ?? "DATA",
            device: J.string(j["device"]),
            sizeKiB: J.int(j["size"]),
            fsSizeKiB: J.int(j["fsSize"]),
            fsUsedKiB: J.int(j["fsUsed"]),
            status: J.string(j["status"]),
            temp: J.int(j["temp"]),
            spinning: J.bool(j["isSpinning"]),
            errors: J.int(j["numErrors"]),
            fsType: J.nonEmpty(j["fsType"])
        )
    }

    var healthy: Bool { status == nil || status == "DISK_OK" }

    var usedFraction: Double? {
        guard let used = fsUsedKiB, let size = fsSizeKiB, size > 0 else { return nil }
        return Double(used) / Double(size)
    }
}

struct Share: Equatable, Identifiable {
    var name: String
    var usedKiB: Int?
    var freeKiB: Int?
    var comment: String?

    var id: String { name }

    init(name: String, usedKiB: Int? = nil, freeKiB: Int? = nil, comment: String? = nil) {
        self.name = name
        self.usedKiB = usedKiB
        self.freeKiB = freeKiB
        self.comment = comment
    }

    init(json j: JSON) {
        self.init(name: J.string(j["name"]) ?? "?", usedKiB: J.int(j["used"]),
                  freeKiB: J.int(j["free"]), comment: J.nonEmpty(j["comment"]))
    }
}

struct StorageInfo: Equatable {
    var state: String
    var parities: [ArrayDisk]
    var disks: [ArrayDisk]
    var caches: [ArrayDisk]
    var parity: ParityStatus
    var shares: [Share]
    var usedKiB: Int?
    var totalKiB: Int?

    init(state: String, parities: [ArrayDisk], disks: [ArrayDisk], caches: [ArrayDisk],
         parity: ParityStatus, shares: [Share], usedKiB: Int? = nil, totalKiB: Int? = nil) {
        self.state = state
        self.parities = parities
        self.disks = disks
        self.caches = caches
        self.parity = parity
        self.shares = shares
        self.usedKiB = usedKiB
        self.totalKiB = totalKiB
    }

    init(json d: JSON) {
        let a = J.map(d["array"])
        let kb = J.map(J.map(a["capacity"])["kilobytes"])
        self.init(
            state: J.string(a["state"]) ?? "UNKNOWN",
            parities: J.list(a["parities"]).map(ArrayDisk.init(json:)),
            disks: J.list(a["disks"]).map(ArrayDisk.init(json:)),
            caches: J.list(a["caches"]).map(ArrayDisk.init(json:)),
            parity: ParityStatus(json: J.map(a["parityCheckStatus"])),
            shares: J.list(d["shares"]).map(Share.init(json:)),
            usedKiB: J.int(kb["used"]),
            totalKiB: J.int(kb["total"])
        )
    }

    var started: Bool { state == "STARTED" }

    var usedFraction: Double? {
        guard let used = usedKiB, let total = totalKiB, total > 0 else { return nil }
        return Double(used) / Double(total)
    }
}

// MARK: - Notifications

struct UnraidNotification: Equatable, Identifiable {
    var id: String
    var title: String
    var subject: String
    var description: String
    var importance: String
    var timestamp: Date?
    var link: String?

    init(id: String, title: String, subject: String, description: String, importance: String,
         timestamp: Date? = nil, link: String? = nil) {
        self.id = id
        self.title = title
        self.subject = subject
        self.description = description
        self.importance = importance
        self.timestamp = timestamp
        self.link = link
    }

    init(json j: JSON) {
        self.init(
            id: J.string(j["id"]) ?? "",
            title: J.string(j["title"]) ?? "",
            subject: J.string(j["subject"]) ?? "",
            description: J.string(j["description"]) ?? "",
            importance: J.string(j["importance"]) ?? "INFO",
            timestamp: J.date(j["timestamp"]),
            link: J.nonEmpty(j["link"])
        )
    }
}

// MARK: - Actions

enum ContainerAction: String { case start, stop, restart, pause, unpause }

enum VmAction: String { case start, stop, pause, resume, forceStop, reboot }

enum ParityAction: String { case start, pause, resume, cancel }

struct Probe: Equatable {
    var hostname: String
    var roles: [String]
    var version: String?
}
