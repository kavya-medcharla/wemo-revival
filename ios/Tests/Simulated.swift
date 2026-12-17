import Foundation

@main struct Simulated {
    static func main() async throws {
        let fixtures = ["Lightswitch-A","Lightswitch-B","Lightswitch-C","Dimmer-D"].enumerated().map {
            SwitchAddress(id: "uuid:" + $0.element, host: "10.0.0." + String($0.offset + 1),
                          port: 49153, name: "Demo")
        }
        var on = false, changed = 0, wrongID = false, disagree = false
        var brightness = 42
        let client = Wemo { request in
            let url = request.url!
            let switchInfo = fixtures.first { $0.host == url.host }!
            if url.path == "/setup.xml" {
                let uid = wrongID ? "wrong" : switchInfo.id
                return Data("<root><device><friendlyName>Demo</friendlyName><UDN>\(uid)</UDN><service><serviceType>\(Wemo.service)</serviceType><controlURL>/upnp/control/basicevent1</controlURL></service></device></root>".utf8)
            }
            precondition(url.path == "/upnp/control/basicevent1")
            let body = String(decoding:request.httpBody!,as:UTF8.self)
            if body.contains("SetBinaryState") {
                changed += 1
                on = body.contains("<BinaryState>1")
                if body.contains("<brightness>83</brightness>") { brightness = 83 }
            }
            let state = disagree && url.host == fixtures[1].host ? !on : on
            return Data("<response><BinaryState>\(state ? 1 : 0)</BinaryState><brightness>\(brightness)</brightness></response>".utf8)
        }
        var catalog = Inventory()
        let found = await client.discover(hosts: fixtures.map(\.host) + ["203.0.113.1",fixtures[0].host])
        catalog.merge(found)
        precondition(catalog.devices.count == 4 && catalog.devices.allSatisfy { $0.name == "Demo" })
        precondition(catalog.lights.count == 4)
        let grouping = Pair(name:"Shared",ids:[fixtures[0].id,fixtures[1].id])
        try catalog.group(grouping)
        do { try catalog.group(grouping); fatalError() } catch WemoError.invalid {}
        do { try catalog.group(Pair(name:"Invalid", ids:[fixtures[2].id,fixtures[3].id])); fatalError() } catch WemoError.invalid {}
        let pair = catalog.lights.first { $0.id == fixtures[0].id }!
        let dimmer = catalog.lights.first { $0.dimmable }!
        catalog.aliases[fixtures[0].id] = "Local"
        catalog.merge([SwitchAddress(id: fixtures[0].id,host:"10.0.0.99",port:49154,name:"Moved")])
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try catalog.save(to: file)
        let restored = try Inventory.load(from: file)
        precondition(restored.lights.count == 3 && restored.pairs[0].ids == grouping.ids)
        precondition(restored.devices.first { $0.id == fixtures[0].id }?.host == "10.0.0.99")
        precondition(restored.name(fixtures[0]) == "Local")
        catalog.remove(fixtures[0].id)
        precondition(catalog.pairs.isEmpty && catalog.aliases.isEmpty && catalog.devices.count == 3)
        print("Discovery, address updates, pairing and persistence passed")
        let first = try await client.set(pair, on:true)
        precondition(first.value?.on == true && changed == 1 && first.readings.count == 2)
        disagree = true
        let mismatch = try? await client.set(pair,on:false)
        precondition(mismatch == nil && changed == 1)
        wrongID = true
        let invalid = try? await client.set(dimmer,on:false)
        precondition(invalid == nil && changed == 1)
        wrongID = false
        let dimmed = try await client.set(dimmer,on:true,brightness:83)
        precondition(dimmed.value?.brightness == 83 && changed == 2)
        on = false
        let blocked = try? await client.set(dimmer,on:true,brightness:83)
        precondition(blocked == nil && changed == 2)
        var stale = 0
        var writes = 0
        var offline = false
        let flaky = Wemo { request in
            if request.url!.path == "/setup.xml" { return try await client.send(request) }
            if offline { throw WemoError.unavailable }
            if request.value(forHTTPHeaderField: "SOAPACTION")!.contains("SetBinaryState") {
                writes += 1
                _ = try await client.send(request)
                stale = 2
                throw URLError(.networkConnectionLost)
            }
            if stale > 0 {
                stale -= 1
                if stale == 1 { throw URLError(.timedOut) }
                return Data("<r><BinaryState>\(on ? 0 : 1)</BinaryState></r>".utf8)
            }
            return try await client.send(request)
        }
        for target in [true, false, true, false] {
            let updated = try await flaky.set(dimmer, on: target)
            precondition(updated.value?.on == target)
        }
        precondition(writes == 4)
        offline = true
        let missing = await flaky.refresh(dimmer)
        precondition(missing.value == nil)
        offline = false
        let recovered = await flaky.refresh(dimmer)
        precondition(recovered.value?.on == false && writes == 4)
        print("Delayed state, lost acknowledgments, repeated toggles and recovery passed")
        print("SOAP, grouped control, conflict, UDN and brightness tests passed")
    }
}
