import Foundation
import Network
import UIKit

final class LanDiscovery: NSObject, ObservableObject, NetServiceBrowserDelegate, NetServiceDelegate {
    static let serviceType = "_photosync._tcp."
    static let defaultPort: UInt16 = 18888

    @Published var peers: [PeerDevice] = []
    private var browser: NetServiceBrowser?
    private var resolvingServices: [NetService] = []

    func startDiscovery() {
        stopDiscovery()
        let b = NetServiceBrowser()
        b.delegate = self
        b.searchForServices(ofType: Self.serviceType, inDomain: "local.")
        browser = b
    }

    func stopDiscovery() {
        browser?.stop()
        browser = nil
        resolvingServices.removeAll()
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        service.delegate = self
        resolvingServices.append(service)
        service.resolve(withTimeout: 5.0)
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didRemove service: NetService, moreComing: Bool) {
        DispatchQueue.main.async {
            self.peers.removeAll { $0.name == service.name }
        }
    }

    func netServiceDidResolveAddress(_ sender: NetService) {
        guard let addrs = sender.addresses else { return }
        for addrData in addrs {
            if let ip = extractIPv4(from: addrData) {
                let peer = PeerDevice(name: sender.name, host: ip, port: UInt16(sender.port))
                DispatchQueue.main.async {
                    if !self.peers.contains(where: { $0.host == peer.host && $0.port == peer.port }) {
                        self.peers.append(peer)
                    }
                }
                break
            }
        }
    }

    private func extractIPv4(from data: Data) -> String? {
        var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        let result = data.withUnsafeBytes { ptr -> Int32 in
            guard let sa = ptr.baseAddress?.assumingMemoryBound(to: sockaddr.self) else { return -1 }
            guard sa.pointee.sa_family == sa_family_t(AF_INET) else { return -1 }
            return getnameinfo(sa, socklen_t(data.count), &hostname, socklen_t(hostname.count), nil, 0, NI_NUMERICHOST)
        }
        if result == 0 {
            let ip = String(cString: hostname)
            if !ip.hasPrefix("127.") { return ip }
        }
        return nil
    }

    static func getLocalIPAddress() -> String? {
        var address: String?
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        if getifaddrs(&ifaddr) == 0 {
            var ptr = ifaddr
            while ptr != nil {
                defer { ptr = ptr?.pointee.ifa_next }
                guard let interface = ptr?.pointee else { continue }
                let addrFamily = interface.ifa_addr.pointee.sa_family
                if addrFamily == UInt8(AF_INET) {
                    let name = String(cString: interface.ifa_name)
                    if name == "en0" || name == "en2" || name == "bridge100" {
                        var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                        getnameinfo(interface.ifa_addr, socklen_t(interface.ifa_addr.pointee.sa_len), &hostname, socklen_t(hostname.count), nil, 0, NI_NUMERICHOST)
                        let ip = String(cString: hostname)
                        if !ip.hasPrefix("127.") {
                            address = ip
                            break
                        }
                    }
                }
            }
            freeifaddrs(ifaddr)
        }
        return address
    }
}
