import Foundation

let local = "http://192.168.1.5:7433"
let ip = "http://100.70.1.2:7433"
let name = "http://mac.example.ts.net:7433"
let funnel = "https://mac.example.ts.net"
let other = "https://some.example.org"

precondition(FlashClient.isLocal(local))
precondition(!FlashClient.isLocal(ip))
precondition(FlashClient.isTailnet(ip))
precondition(FlashClient.isTailnet(name))
precondition(FlashClient.isTailnet(funnel))
precondition(!FlashClient.isTailnet("http://100.128.1.2:7433"))
precondition(!FlashClient.isTailnet("https://ts.net.example.org"))
precondition(FlashClient.routeLabel(funnel, tunnel: nil) == "Tailscale (Funnel not verified)")
precondition(FlashClient.routeLabel(funnel, tunnel: funnel) == "Flash tunnel")
precondition(FlashClient.routeLabel(name, tunnel: nil) == "Private Tailscale")
precondition(FlashClient.routeLabel(other, tunnel: nil) == "HTTPS address (not verified)")
let pairing = Pairing(address: local, addresses: [local, ip, name, funnel], key: "fixture", tunnelAddress: funnel)
precondition(FlashClient.routeOrder(pairing) == [local, funnel, ip, name])

// Decode the exact previous shape: the new optional property must not
// sign out people who update an existing paired Watch.
let old = Data("""
{"id":"old","address":"http://100.70.1.2:7433","addresses":["http://100.70.1.2:7433"],"key":"fixture"}
""".utf8)
let decoded = try JSONDecoder().decode(Pairing.self, from: old)
precondition(decoded.tunnelAddress == nil && decoded.key == "fixture")
precondition(FlashClient.routeOrder(decoded) == [ip])
print("14 route and pairing checks passed")
