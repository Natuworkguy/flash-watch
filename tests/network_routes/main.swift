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
// The Computers badge uses the saved addresses, not the selected route
// or the mere existence of HTTPS. A confirmed Funnel is public, but not
// necessarily reachable from this watch on cellular.
let privateBadge = "Tailscale address saved; a private route requires Tailscale"
let funnelBadge = "Tailscale Funnel configured; cellular access not verified"
precondition(FlashClient.tailnetBadgeLabel(Pairing(address: local, addresses: [local, other], key: "fixture")) == nil)
precondition(FlashClient.tailnetBadgeLabel(Pairing(address: local, addresses: [local, ip], key: "fixture")) == privateBadge)
precondition(FlashClient.tailnetBadgeLabel(Pairing(address: funnel, addresses: [funnel], key: "fixture")) == privateBadge)
precondition(FlashClient.tailnetBadgeLabel(pairing) == funnelBadge)
precondition(FlashClient.tailnetBadgeLabel(decoded) == privateBadge)
let alternate = "https://mac.example.ts.net:8443"
let normalizedAlternate = try FlashClient.normalized(alternate)
precondition(normalizedAlternate == alternate)
precondition(FlashClient.tailnetBadgeLabel(Pairing(address: local, addresses: [local, alternate], key: "fixture", tunnelAddress: alternate)) == funnelBadge)
precondition(FlashClient.tailnetBadgeLabel(Pairing(address: local, addresses: [local, other], key: "fixture", tunnelAddress: other)) == nil)
precondition(FlashClient.displayAddress(alternate) == "mac.example.ts.net:8443")
precondition(FlashClient.displayAddress(funnel) == "mac.example.ts.net")
precondition(FlashClient.probeTimeout(local, tunnel: alternate) == 3)
precondition(FlashClient.probeTimeout(ip, tunnel: alternate) == 3)
precondition(FlashClient.probeTimeout(alternate, tunnel: alternate) == 15)
precondition(FlashClient.probeTimeout(other, tunnel: alternate) == 10)
let onState = JSON(any: ["status": ["tunnel": ["state": "on", "url": alternate]]])
let offState = JSON(any: ["status": ["tunnel": ["state": "off", "url": ""]]])
let startingState = JSON(any: ["status": ["tunnel": ["state": "starting", "url": ""]]])
precondition(FlashClient.tunnelHint(onState) == alternate)
precondition(FlashClient.tunnelHint(offState) == "")
precondition(FlashClient.tunnelHint(startingState) == nil)
precondition(FlashClient.tunnelHint(JSON(any: [String: Any]())) == nil)
print("32 route and pairing checks passed")
