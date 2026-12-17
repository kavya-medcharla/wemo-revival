import Foundation

@main struct ReadOnly {
    static func main() async throws {
        var catalog = Inventory()
        catalog.merge(await Wemo().discover())
        if let path = CommandLine.arguments.dropFirst().first {
            let pairs = try JSONDecoder().decode([Pair].self, from: Data(contentsOf: URL(fileURLWithPath: path)))
            for pair in pairs { try catalog.group(pair) }
        }
        if CommandLine.arguments.count == 3 {
            try catalog.save(to: URL(fileURLWithPath: CommandLine.arguments[2]))
        }
        print("Discovered", catalog.devices.count, "devices,", catalog.lights.count, "lights")
        guard !catalog.devices.isEmpty else { throw WemoError.unavailable }
        try await withThrowingTaskGroup(of: Int.self) { group in
            for light in catalog.lights {
                group.addTask {
                    let result = await Wemo().refresh(light)
                    guard result.readings.count == light.switches.count else { throw WemoError.unavailable }
                    return result.value?.brightness == nil ? 0 : 1
                }
            }
            var dimmers = 0
            for try await n in group { dimmers += n }
            print("All device reads succeeded,", dimmers, "brightness readings")
        }
    }
}
