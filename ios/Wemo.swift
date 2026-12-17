import Foundation
import Darwin

struct SwitchAddress: Identifiable, Hashable, Codable {
    let id: String
    let host: String
    let port: Int
    let name: String
    var dimmable: Bool { id.lowercased().hasPrefix("uuid:dimmer-") }

    static func isPrivate(_ ip: String) -> Bool {
        let parts = ip.components(separatedBy: ".").compactMap(UInt8.init)
        guard parts.count == 4, parts.map({String($0)}).joined(separator: ".") == ip else { return false }
        return parts[0] == 10 || (parts[0] == 192 && parts[1] == 168)
            || (parts[0] == 172 && (16...31).contains(parts[1]))
    }
}

struct Light: Identifiable {
    let name: String
    let switches: [SwitchAddress]
    var id: String { switches[0].id }
    var dimmable: Bool { switches.count == 1 && switches[0].dimmable }
    var symbol: String { dimmable ? "sun.max" : switches.count == 2 ? "lightbulb.2" : "lightbulb" }
}

struct Pair: Codable, Identifiable {
    let name: String
    let ids: [String]
    var id: String { ids.first ?? "" }
}

struct Inventory: Codable {
    var devices = [SwitchAddress]()
    var pairs = [Pair]()
    var aliases = [String:String]()

    func name(_ d: SwitchAddress) -> String { aliases[d.id] ?? d.name }

    mutating func merge(_ incoming: [SwitchAddress]) {
        // A partial scan must not delete an offline switch or break a pair.
        for device in incoming {
            devices.removeAll { $0.id == device.id }
            devices.append(device)
        }
        devices.sort { $0.id < $1.id }
    }

    mutating func group(_ pair: Pair) throws {
        let ids = Set(pair.ids)
        guard pair.ids.count == 2, ids.count == 2,
              !pair.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              pairs.allSatisfy({ ids.isDisjoint(with: $0.ids) }),
              devices.filter({ ids.contains($0.id) && !$0.dimmable }).count == 2
        else { throw WemoError.invalid }
        pairs.append(pair)
    }

    mutating func remove(_ id: String) {
        devices.removeAll { $0.id == id }
        aliases[id] = nil
        pairs.removeAll { $0.ids.contains(id) }
    }

    var lights: [Light] {
        var remaining = devices
        var result = [Light]()
        for pair in pairs {
            let members = pair.ids.compactMap { id in remaining.first { $0.id == id } }
            guard members.count == 2 else { continue }
            result.append(Light(name: pair.name, switches: members))
            remaining.removeAll { pair.ids.contains($0.id) }
        }
        for d in remaining {
            let duplicate = remaining.contains { $0.id != d.id && name($0) == name(d) }
            let label = duplicate ? name(d) + " · " + d.id.suffix(6) : name(d)
            result.append(Light(name: String(label), switches: [d]))
        }
        return result.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func save(to file: URL) throws {
        try JSONEncoder().encode(self).write(to: file, options: .atomic)
    }

    static func load(from file: URL) throws -> Self {
        try JSONDecoder().decode(Self.self, from: Data(contentsOf: file))
    }
}

// Bonjour supplies candidate addresses only. No HomeKit pairing or control.
private final class Browser: NSObject, NetServiceBrowserDelegate, NetServiceDelegate {
    private let browser = NetServiceBrowser()
    private var services = [NetService]()
    private var hosts = Set<String>()

    static func browse() async -> [String] {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: Browser().collect())
            }
        }
    }

    private func collect() -> [String] {
        browser.delegate = self
        browser.searchForServices(ofType: "_hap._tcp.", inDomain: "local.")
        RunLoop.current.run(until: Date().addingTimeInterval(4))
        browser.stop()
        services.forEach { $0.stop() }
        return Array(hosts)
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        services.append(service)
        service.delegate = self
        service.resolve(withTimeout: 3)
    }

    func netServiceDidResolveAddress(_ sender: NetService) {
        for address in sender.addresses ?? [] {
            guard address.count >= MemoryLayout<sockaddr_in>.size else { continue }
            var socket = address.withUnsafeBytes { $0.loadUnaligned(as: sockaddr_in.self) }
            guard socket.sin_family == AF_INET else { continue }
            var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            guard inet_ntop(AF_INET, &socket.sin_addr, &buffer, socklen_t(buffer.count)) != nil else { continue }
            let host = String(cString: buffer)
            if SwitchAddress.isPrivate(host) { hosts.insert(host) }
        }
    }
}

struct Reading: Equatable {
    let on: Bool
    let brightness: Int?
}

struct Circuit {
    let light: Light
    let readings: [String: Reading]

    var conflict: Bool { Set(readings.values.map(\.on)).count > 1 }
    var target: SwitchAddress? {
        conflict ? nil : light.switches.first { readings[$0.id] != nil }
    }
    var value: Reading? { target.flatMap { readings[$0.id] } }
}

enum WemoError: Error { case invalid, unavailable, unconfirmed }

private final class XMLFields: NSObject, XMLParserDelegate {
    var fields = [String:String]()
    private var text = ""
    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String:String] = [:]) { text = "" }
    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }
    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        fields[elementName] = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if elementName == "service", fields["serviceType"] == Wemo.service {
            fields["path"] = fields["controlURL"]
        }
    }
    static func parse(_ data: Data) throws -> [String:String] {
        let parser = XMLParser(data: data)
        let delegate = XMLFields()
        parser.shouldProcessNamespaces = true
        parser.delegate = delegate
        guard parser.parse(), delegate.fields["Fault"] == nil else { throw WemoError.invalid }
        return delegate.fields
    }
}

private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct Wemo {
    static let service = "urn:Belkin:service:basicevent:1"
    static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForResource = 5
        return URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
    }()
    var send: (URLRequest) async throws -> Data = { request in
        let (data, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw WemoError.unavailable }
        return data
    }

    private func probe(_ host: String, preferred: Int) async throws -> (SwitchAddress, URL) {
        guard SwitchAddress.isPrivate(host) else { throw WemoError.invalid }
        let ports = [preferred] + [49152,49153,49154,49155].filter { $0 != preferred }
        for port in ports where (49152...49155).contains(port) {
            let url = URL(string: "http://\(host):\(port)/setup.xml")!
            guard let data = try? await send(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 2)),
                  let info = try? XMLFields.parse(data) else { continue }
            guard let uid = info["UDN"],
                  ["uuid:lightswitch-", "uuid:dimmer-"].contains(where: { uid.lowercased().hasPrefix($0) }),
                  let path = info["path"], path.hasPrefix("/upnp/control/") else { continue }
            let name = info["friendlyName"].flatMap { $0.isEmpty ? nil : $0 } ?? "Light"
            let device = SwitchAddress(id: uid, host: host, port: port, name: name)
            return (device, url.deletingLastPathComponent().appendingPathComponent(String(path.dropFirst())))
        }
        throw WemoError.unavailable
    }

    func endpoint(_ device: SwitchAddress) async throws -> URL {
        let (found, url) = try await probe(device.host, preferred: device.port)
        guard found.id == device.id else { throw WemoError.invalid }
        return url
    }

    func discover(hosts: [String]? = nil) async -> [SwitchAddress] {
        let candidates: [String]
        if let hosts { candidates = hosts } else { candidates = await Browser.browse() }
        return await withTaskGroup(of: SwitchAddress?.self) { group in
            var found = [SwitchAddress]()
            for host in Set(candidates) {
                group.addTask { try? await probe(host, preferred: 49153).0 }
            }
            for await device in group {
                if let device { found.append(device) }
            }
            return found
        }
    }

    private func call(_ url: URL, _ action: String, _ args: String = "") async throws -> [String:String] {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 2)
        request.setValue("close", forHTTPHeaderField: "Connection")
        request.httpMethod = "POST"
        request.setValue("text/xml; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.setValue("\"\(Self.service)#\(action)\"", forHTTPHeaderField: "SOAPACTION")
        request.httpBody = Data("""
        <?xml version="1.0" encoding="utf-8"?>
        <s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">
        <s:Body><u:\(action) xmlns:u="\(Self.service)">\(args)</u:\(action)></s:Body></s:Envelope>
        """.utf8)
        return try XMLFields.parse(await send(request))
    }

    private func read(_ url: URL) async throws -> Reading {
        let fields = try await call(url, "GetBinaryState")
        guard let state = fields["BinaryState"], ["0","1"].contains(state) else { throw WemoError.invalid }
        return Reading(on: state == "1", brightness: fields["brightness"].flatMap(Int.init))
    }

    // Keep verified URLs only for the duration of this operation.
    private func parallel<T: Sendable>(_ light: Light,
                                       _ fetch: @escaping (SwitchAddress) async -> T?) async -> [String:T] {
        await withTaskGroup(of: (String,T?).self) { group in
            for device in light.switches {
                group.addTask { (device.id, await fetch(device)) }
            }
            var results = [String:T]()
            for await (id, value) in group { results[id] = value }
            return results
        }
    }

    private func resolve(_ light: Light) async -> [String:URL] {
        await parallel(light) { try? await endpoint($0) }
    }

    private func sample(_ light: Light, _ urls: [String:URL]) async -> Circuit {
        let readings: [String:Reading] = await parallel(light) { device in
            guard let url = urls[device.id] else { return nil }
            return try? await read(url)
        }
        return Circuit(light: light, readings: readings)
    }

    func refresh(_ light: Light) async -> Circuit {
        let urls = await resolve(light)
        let first = await sample(light, urls)
        guard first.value == nil, !urls.isEmpty else { return first }
        try? await Task.sleep(nanoseconds: 400_000_000)
        return await sample(light, urls)
    }

    func set(_ light: Light, on: Bool, brightness: Int? = nil) async throws -> Circuit {
        let urls = await resolve(light)
        var current = await sample(light, urls)
        if current.value == nil {
            try await Task.sleep(nanoseconds: 350_000_000)
            current = await sample(light, urls)
        }
        guard let device = current.target, let value = current.value,
              let url = urls[device.id] else { throw WemoError.unavailable }
        if brightness == nil && value.on == on { return current }
        var args = "<BinaryState>\(on ? 1 : 0)</BinaryState>"
        if let level = brightness {
            guard light.dimmable, value.on, on, (1...100).contains(level) else { throw WemoError.invalid }
            args += "<brightness>\(level)</brightness>"
        }
        // A switch can apply a command before closing the socket or returning
        // malformed XML. Never resend a write. Confirm using fresh reads.
        try Task.checkCancellation()
        _ = try? await call(url, "SetBinaryState", args)
        for delay in [40, 160, 400, 800, 1200] {
            try await Task.sleep(nanoseconds: UInt64(delay) * 1_000_000)
            let result = await sample(light, urls)
            if result.value?.on == on, brightness == nil || result.value?.brightness == brightness {
                return result
            }
        }
        throw WemoError.unconfirmed
    }
}
