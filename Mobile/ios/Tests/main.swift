import Foundation

let rules = try String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8)
let server = try ServerAddress("https://bot.example.ts.net")
precondition(ServerAddress.scanned(server.origin) == server)
for invalid in ["http://bot.example.ts.net", "bot.example.ts.net", "https://example.com",
                "https://user@bot.example.ts.net", "usualbot://setup?address=foo",
                server.origin + "/api", server.origin + "?token=test", server.origin + ":8443"] {
    precondition(ServerAddress.scanned(invalid) == nil)
}
print("Verified private QR origins and rejected unrelated codes.")
checkPairingCodes()
checkPublicCodes()
let publicScan = "https://chat.example.org/#iolite-pair=" + String(repeating: "q", count: 43)
precondition(ScannedCode.forScan(publicScan, pairHost: nil) != nil)
precondition(ScannedCode.forScan(publicScan, pairHost: "elsewhere.example.org") == nil)
for bad in ["127.0.0.1", "chat.internal", "chat.local", "chat.example.org:443", "a@chat.example.org"] {
    precondition(ScannedCode.forScan(publicScan.replacingOccurrences(of: "chat.example.org", with: bad), pairHost: nil) == nil)
}
await checkPairing()
await checkPairing(pairHost: "chat.example.com")
await checkRenewals()
await checkSignOut()
var ran = 0
var failed = 0
for line in rules.split(separator: "\n") where !line.hasPrefix("#") {
    let row = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
    let got: String
    switch row[0] {
    case "address":
        do {
            let address = try ServerAddress(row[1])
            got = (address.isTailnet ? "tailnet " : "custom ") + address.origin
        } catch { got = error.rawValue }
    case "link": got = server.destination(of: row[1]).rawValue
    default: got = "unknown kind"
    }
    ran += 1
    if got != row[2] {
        failed += 1
        print("FAIL \(row[0]) \(row[1]): expected \(row[2]), got \(got)")
    }
}
print("\(ran - failed) of \(ran) address rules passed.")
exit(failed == 0 && ran > 0 ? 0 : 1)
