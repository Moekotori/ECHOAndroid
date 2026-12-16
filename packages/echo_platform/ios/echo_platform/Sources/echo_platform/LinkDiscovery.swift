import Darwin
import Flutter
import Foundation

final class LinkDiscovery: NSObject, FlutterStreamHandler, NetServiceBrowserDelegate, NetServiceDelegate {
    private var browser: NetServiceBrowser?
    private var services: [String: NetService] = [:]
    private var devices: [String: [String: Any]] = [:]
    private var sink: FlutterEventSink?

    func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
        stop()
        sink = events
        events([])
        let browser = NetServiceBrowser()
        self.browser = browser
        browser.delegate = self
        browser.searchForServices(ofType: "_echo-link._tcp.", inDomain: "local.")
        return nil
    }

    func onCancel(withArguments arguments: Any?) -> FlutterError? {
        stop()
        return nil
    }

    private func stop() {
        browser?.delegate = nil
        browser?.stop()
        browser = nil
        for service in services.values {
            service.delegate = nil
            service.stop()
        }
        services.removeAll()
        devices.removeAll()
        sink = nil
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didNotSearch errorDict: [String: NSNumber]) {
        guard self.browser === browser else { return }
        sink?(FlutterError(code: "linkDiscovery", message: "Local network discovery unavailable", details: nil))
        stop()
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        guard browser === self.browser, services[service.name] == nil, services.count < 64 else { return }
        services[service.name] = service
        service.delegate = self
        service.resolve(withTimeout: 4)
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didRemove service: NetService, moreComing: Bool) {
        guard self.browser === browser, let removed = services.removeValue(forKey: service.name) else { return }
        removed.delegate = nil
        removed.stop()
        if devices.removeValue(forKey: service.name) != nil { publish() }
    }

    func netService(_ sender: NetService, didNotResolve errorDict: [String: NSNumber]) {
        guard services[sender.name] === sender else { return }
        sender.delegate = nil
        services.removeValue(forKey: sender.name)
    }

    func netServiceDidResolveAddress(_ sender: NetService) {
        guard services[sender.name] === sender, (1...65535).contains(sender.port),
              let host = sender.addresses?.compactMap(Self.ipv4Address).first else { return }
        let txt = sender.txtRecordData().map(NetService.dictionary(fromTXTRecord:)) ?? [:]
        devices[sender.name] = [
            "serviceName": sender.name, "host": host, "port": sender.port,
            "txt": txt.compactMapValues { String(data: $0, encoding: .utf8) }
        ]
        publish()
    }

    // GPUI advertises IPv4 LAN addresses. Use the same origin as a pasted PC pairing link.
    private static func ipv4Address(_ data: Data) -> String? {
        guard data.count >= MemoryLayout<sockaddr_in>.size else { return nil }
        var address = sockaddr_in()
        _ = withUnsafeMutableBytes(of: &address) { data.copyBytes(to: $0) }
        guard Int32(address.sin_family) == AF_INET else { return nil }
        var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        guard inet_ntop(AF_INET, &address.sin_addr, &buffer, socklen_t(INET_ADDRSTRLEN)) != nil else { return nil }
        return String(cString: buffer)
    }

    private func publish() {
        sink?(devices.keys.sorted().compactMap { devices[$0] })
    }
}
