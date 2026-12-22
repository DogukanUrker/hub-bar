// Checks app/Sources/Status.swift against an answer from a server. Runs on Linux and macOS.
import Foundation

let data = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
let real = try JSONDecoder().decode(Status.self, from: data)
var failures = 0
func check(_ name: String, _ ok: Bool) { print(ok ? "ok  " : "FAIL", name); if !ok { failures += 1 } }

check("answer decodes", real.memory.total > 0 && real.history.cpu.count == 120)
print("     ", Show.size(real.memory.used), Show.size(real.disks[0].free), Show.rate(real.disks[0].read), Show.duration(real.uptime))
check("sizes", Show.size(12_139_028_480) == "11.3 GB" && Show.size(577_536) == "1 MB")
check("durations", Show.duration(30) == "<1 min" && Show.duration(3_700) == "1 hr 1 min" && Show.duration(3_014_033) == "34 days")

func link(_ text: String) -> String? { Address.url(text)?.absoluteString }
check("plain addresses", link("server") == "http://server:1131/status.json" && link(" 10.0.0.5:80 ") == "http://10.0.0.5:80/status.json")
check("full links", link("https://a.example.com/hub/") == "https://a.example.com/hub/status.json"
    && link("http://server:1131/status.json") == "http://server:1131/status.json")
check("not an address", link("") == nil && link("http://") == nil && link("ftp://server") == nil)

let small = #"{"time":1,"uptime":2,"cpu":{"percent":1,"load":0,"cores":[1]},"gpu":{"name":"x","percent":1,"used":0,"total":0},"memory":{"used":1,"total":2,"swapUsed":0,"swapTotal":0},"disks":[],"network":{"down":0,"up":0},"problems":[],"history":{"cpu":[],"gpu":[null],"vram":[],"ram":[],"io":[],"net":[]}}"#
check("optional parts can be missing", (try? JSONDecoder().decode(Status.self, from: Data(small.utf8))) != nil)

let t = real.time
var rules = AlertRules(seenUntil: t)
var s = real
check("old jobs stay quiet", rules.jobs(in: s).isEmpty)
s.finished = [.init(name: "long", code: 0, end: t + 5, seconds: 900), .init(name: "short", code: 0, end: t + 4, seconds: 20),
              .init(name: "bad", code: 1, end: t + 3, seconds: 20), .init(name: "killed", code: nil, end: t + 2, seconds: 20)]
check("long, failed and killed jobs alert", rules.jobs(in: s).map(\.title) == ["killed stopped", "bad failed", "long finished"])
check("no alert twice", rules.jobs(in: s).isEmpty)
s.problems = ["A"]
check("problems at launch stay quiet", rules.newProblems(in: s).isEmpty)
s.problems = ["A", "B"]
check("new problem alerts once", rules.newProblems(in: s).map(\.body) == ["B."] && rules.newProblems(in: s).isEmpty)
exit(failures == 0 ? 0 : 1)
