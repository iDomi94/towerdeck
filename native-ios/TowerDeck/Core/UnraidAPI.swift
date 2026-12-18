import Foundation

/// Everything the screens need from a server. Implemented by `UnraidAPI`
/// (real server) and `DemoAPI` (offline sample data).
@MainActor
protocol ServerAPI: AnyObject {
    func probe() async throws -> Probe
    func dashboard() async throws -> Dashboard
    func containers() async throws -> [DockerContainer]
    func containerLogs(_ id: String, tail: Int) async throws -> [LogLine]
    func vms() async throws -> [VirtualMachine]
    func storage() async throws -> StorageInfo
    func notifications(archived: Bool) async throws -> [UnraidNotification]

    func containerAction(_ id: String, _ action: ContainerAction) async throws
    func updateContainer(_ id: String) async throws
    func updateAllContainers() async throws
    func checkForUpdates() async throws
    func vmAction(_ id: String, _ action: VmAction) async throws
    func setArrayState(start: Bool) async throws
    func parityCheck(_ action: ParityAction, correct: Bool) async throws
    func archiveNotification(_ id: String) async throws
    func archiveAll() async throws
    func deleteNotification(_ id: String, archived: Bool) async throws
}

/// Typed wrapper around the Unraid GraphQL API.
///
/// Requires Unraid API 4.29 or newer (validated by tool/validate_graphql.sh).
@MainActor
final class UnraidAPI: ServerAPI {
    let client: UnraidClient

    /// The server pulls the image before answering, which can take minutes.
    static let updateTimeout: TimeInterval = 10 * 60

    init(client: UnraidClient) { self.client = client }

    // MARK: Queries

    /// Cheap call used to validate a connection; returns hostname and roles.
    func probe() async throws -> Probe {
        let d = try await client.execute("""
            query Probe {
              info { os { hostname } versions { core { unraid } } }
              me { roles }
            }
            """)
        let info = J.map(d["info"])
        let core = J.map(J.map(info["versions"])["core"])
        return Probe(
            hostname: J.string(J.map(info["os"])["hostname"]) ?? "Unraid",
            roles: (J.map(d["me"])["roles"] as? [Any])?.compactMap(J.string) ?? [],
            version: J.string(core["unraid"])
        )
    }

    func dashboard() async throws -> Dashboard {
        let d = try await client.execute("""
            query Dashboard {
              info {
                os { hostname uptime }
                cpu { brand threads }
                versions { core { unraid api } }
              }
              metrics {
                cpu { percentTotal }
                memory { total available percentTotal }
              }
              array {
                state
                capacity { kilobytes { used total } }
                parityCheckStatus { status progress running paused errors date }
              }
              docker { containers { state isUpdateAvailable } }
              vms { domains { state } }
              notifications { overview { unread { info warning alert } } }
              me { roles }
            }
            """)
        return Dashboard(json: d)
    }

    func containers() async throws -> [DockerContainer] {
        let d = try await client.execute("""
            query Containers {
              docker {
                containers {
                  id names image state status autoStart isUpdateAvailable
                  webUiUrl iconUrl projectUrl supportUrl
                  ports { privatePort publicPort type }
                }
              }
            }
            """)
        return J.list(J.map(d["docker"])["containers"])
            .map(DockerContainer.init(json:))
            .sorted { $0.name.lowercased() < $1.name.lowercased() }
    }

    func containerLogs(_ id: String, tail: Int = 200) async throws -> [LogLine] {
        let d = try await client.execute("""
            query Logs($id: PrefixedID!, $tail: Int) {
              docker { logs(id: $id, tail: $tail) { lines { timestamp message } } }
            }
            """, variables: ["id": id, "tail": tail])
        return J.list(J.map(J.map(d["docker"])["logs"])["lines"]).map(LogLine.init(json:))
    }

    func vms() async throws -> [VirtualMachine] {
        let d = try await client.execute("query Vms { vms { domains { id name state } } }")
        return J.list(J.map(d["vms"])["domains"])
            .map(VirtualMachine.init(json:))
            .sorted { $0.name.lowercased() < $1.name.lowercased() }
    }

    func storage() async throws -> StorageInfo {
        let disk = "id name type device size fsSize fsUsed status temp isSpinning numErrors fsType"
        let d = try await client.execute("""
            query Storage {
              array {
                state
                capacity { kilobytes { used total } }
                parityCheckStatus { status progress running paused correcting errors date duration speed }
                parities { \(disk) }
                disks { \(disk) }
                caches { \(disk) }
              }
              shares { name used free comment }
            }
            """)
        return StorageInfo(json: d)
    }

    func notifications(archived: Bool) async throws -> [UnraidNotification] {
        let d = try await client.execute("""
            query Notifications($filter: NotificationFilter!) {
              notifications {
                list(filter: $filter) { id title subject description importance timestamp link }
              }
            }
            """, variables: ["filter": ["type": archived ? "ARCHIVE" : "UNREAD", "offset": 0, "limit": 50]])
        return J.list(J.map(d["notifications"])["list"]).map(UnraidNotification.init(json:))
    }

    // MARK: Mutations

    func containerAction(_ id: String, _ action: ContainerAction) async throws {
        do {
            try await client.execute(
                "mutation($id: PrefixedID!) { docker { \(action.rawValue)(id: $id) { id state } } }",
                variables: ["id": id]
            )
        } catch let e as UnraidApiError where action == .restart && e.kind == .unsupported {
            // `restart` only exists since API 4.36.
            try await containerAction(id, .stop)
            try await containerAction(id, .start)
        }
    }

    func updateContainer(_ id: String) async throws {
        try await client.execute(
            "mutation($id: PrefixedID!) { docker { updateContainer(id: $id) { id } } }",
            variables: ["id": id], timeout: Self.updateTimeout
        )
    }

    func updateAllContainers() async throws {
        try await client.execute("mutation { docker { updateAllContainers { id } } }",
                                 timeout: Self.updateTimeout * 4)
    }

    /// Re-checks every image against its registry (the WebGUI's "Check for
    /// Updates"). Unraid rewrites its update cache after a container update,
    /// so until this runs other containers report an unknown status.
    func checkForUpdates() async throws {
        try await client.execute("mutation { refreshDockerDigests }", timeout: Self.updateTimeout)
    }

    func vmAction(_ id: String, _ action: VmAction) async throws {
        try await client.execute("mutation($id: PrefixedID!) { vm { \(action.rawValue)(id: $id) } }",
                                 variables: ["id": id])
    }

    func setArrayState(start: Bool) async throws {
        try await client.execute(
            "mutation($input: ArrayStateInput!) { array { setState(input: $input) { state } } }",
            variables: ["input": ["desiredState": start ? "START" : "STOP"]]
        )
    }

    func parityCheck(_ action: ParityAction, correct: Bool = false) async throws {
        if action == .start {
            try await client.execute("mutation($c: Boolean!) { parityCheck { start(correct: $c) } }",
                                     variables: ["c": correct])
        } else {
            try await client.execute("mutation { parityCheck { \(action.rawValue) } }")
        }
    }

    func archiveNotification(_ id: String) async throws {
        try await client.execute("mutation($id: PrefixedID!) { archiveNotification(id: $id) { id } }",
                                 variables: ["id": id])
    }

    func archiveAll() async throws {
        try await client.execute("mutation { archiveAll { unread { total } } }")
    }

    func deleteNotification(_ id: String, archived: Bool) async throws {
        try await client.execute(
            "mutation($id: PrefixedID!, $type: NotificationType!) { deleteNotification(id: $id, type: $type) { archive { total } } }",
            variables: ["id": id, "type": archived ? "ARCHIVE" : "UNREAD"]
        )
    }
}
