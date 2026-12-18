import Foundation
import Testing
@testable import TowerDeck

/// Parses a JSON literal the way URLSession data arrives.
func json(_ text: String) -> JSON {
    try! JSONSerialization.jsonObject(with: Data(text.utf8)) as! JSON
}

@Suite struct DashboardParsing {
    // Shape taken from a real Unraid 7.3.1 / API 4.37.4 response.
    let sample = json("""
    {
      "info": {
        "os": {"hostname": "Tower", "uptime": "2026-09-26T19:36:31.199Z"},
        "cpu": {"brand": "Ryzen 9 7900X 12-Core Processor", "threads": 24},
        "versions": {"core": {"unraid": "7.3.1", "api": "4.37.4+ad268301"}}
      },
      "metrics": {
        "cpu": {"percentTotal": 13.43},
        "memory": {"total": 66549534720, "available": 35000000000, "percentTotal": 46.96}
      },
      "array": {
        "state": "STARTED",
        "capacity": {"kilobytes": {"used": "51918076944", "total": "67398805590"}},
        "parityCheckStatus": {"status": "COMPLETED", "progress": 0, "running": null, "date": "2026-09-27T07:24:22.000Z"}
      },
      "docker": {"containers": [
        {"state": "RUNNING", "isUpdateAvailable": true},
        {"state": "RUNNING", "isUpdateAvailable": false},
        {"state": "EXITED", "isUpdateAvailable": null}
      ]},
      "vms": {"domains": [{"state": "RUNNING"}, {"state": "SHUTOFF"}]},
      "notifications": {"overview": {"unread": {"info": 29, "warning": 1, "alert": 0}}},
      "me": {"roles": ["VIEWER"]}
    }
    """)

    @Test func parsesAllSections() throws {
        let d = Dashboard(json: sample)
        #expect(d.hostname == "Tower")
        #expect(d.unraidVersion == "7.3.1")
        #expect(d.threads == 24)
        #expect(d.arrayState == "STARTED")
        #expect(d.arrayUsedKiB == 51_918_076_944) // string BigInt
        #expect(abs(try #require(d.arrayFraction) - 0.77) < 0.01)
        #expect(d.parity.status == "COMPLETED")
        #expect(!d.parity.active)
        #expect(d.containersRunning == 2)
        #expect(d.containersTotal == 3)
        #expect(d.updatesAvailable == 1)
        #expect(d.vmsRunning == 1)
        #expect(d.unread.total == 30)
        #expect(d.roles == ["VIEWER"])
        #expect(d.uptime != nil)
        #expect(d.cpuPercent == 13.43)
    }

    @Test func toleratesMissingSections() {
        let d = Dashboard(json: [:])
        #expect(d.hostname == "Unraid")
        #expect(d.arrayFraction == nil)
        #expect(d.containersTotal == 0)
    }
}

@Test func containerStripsSlashAndParsesPorts() {
    let c = DockerContainer(json: json("""
    {"id": "abc:123", "names": ["/bitwarden"], "image": "vaultwarden/server", "state": "RUNNING",
     "status": "Up 2 days (healthy)", "autoStart": true, "isUpdateAvailable": false,
     "webUiUrl": "http://192.168.86.230:4743/admin", "iconUrl": "",
     "ports": [{"privatePort": 80, "publicPort": 4743, "type": "TCP"}]}
    """))
    #expect(c.name == "bitwarden")
    #expect(c.running)
    #expect(c.autoStart)
    #expect(c.iconUrl == nil)
    #expect(c.ports.first?.description == "4743 → 80/TCP")
}

@Test func diskUsageAndHealth() throws {
    let d = ArrayDisk(json: json("""
    {"name": "disk1", "type": "DATA", "fsSize": 11998001574, "fsUsed": 10501015052,
     "status": "DISK_OK", "temp": 37, "isSpinning": true}
    """))
    #expect(d.healthy)
    #expect(d.spinning == true)
    #expect(abs(try #require(d.usedFraction) - 0.875) < 0.001)
    #expect(!ArrayDisk(json: ["name": "disk2", "status": "DISK_DSBL"]).healthy)
}

@Test func booleansAreNotNumbers() {
    let j = json(#"{"one": 1, "yes": true}"#)
    #expect(J.int(j["one"]) == 1)
    #expect(J.bool(j["one"]) == nil)
    #expect(J.bool(j["yes"]) == true)
    #expect(J.int(j["yes"]) == nil)
}

@Suite struct Formatting {
    @Test func bytesUseSIUnits() {
        #expect(Format.bytes(0.0) == "0 B")
        #expect(Format.bytes(1500.0) == "1.5 KB")
        #expect(Format.bytes(12e12) == "12.0 TB")
        #expect(Format.bytes(nil as Double?) == "–")
    }

    @Test func kibConvertsFromKiB() {
        // 12 TB drive as reported by Unraid.
        #expect(Format.kib(11_718_885_324) == "12.0 TB")
    }

    @Test func duration() {
        #expect(Format.duration(13 * 86400 + 5 * 3600) == "13d 5h")
        #expect(Format.duration(3 * 3600 + 7 * 60) == "3h 7m")
        #expect(Format.duration(9 * 60) == "9m")
    }
}

@Suite struct ServerAddress {
    @Test func addsHttpByDefault() {
        #expect(parseServerAddress("192.168.1.10")?.absoluteString == "http://192.168.1.10")
        #expect(parseServerAddress(" tower.local:8080 ")?.absoluteString == "http://tower.local:8080")
    }

    @Test func keepsHttpsAndStripsPaths() {
        #expect(parseServerAddress("https://tower.local/Dashboard")?.absoluteString == "https://tower.local")
    }

    @Test func rejectsGarbage() {
        #expect(parseServerAddress("") == nil)
        #expect(parseServerAddress("ftp://x") == nil)
    }
}
