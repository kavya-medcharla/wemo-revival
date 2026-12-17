import SwiftUI

@main struct RevivalApp: App {
    var body: some Scene { WindowGroup { HomeView() } }
}

@MainActor final class Home: ObservableObject {
    @Published var circuits = [String:Circuit]()
    @Published var busy = false
    @Published var errors = Set<String>()
    @Published var pending = [String:Reading]()
    let client = Wemo()

    @Published private(set) var inventory = Inventory()
    @Published var notice = ""
    private let file = URL.applicationSupportDirectory.appending(path: "inventory.json")
    var lights: [Light] { inventory.lights }

    init() {
        do {
            var directory = file.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try directory.setResourceValues(values)
            if FileManager.default.fileExists(atPath: file.path) { inventory = try Inventory.load(from: file) }
        } catch { notice = "Could not load saved lights." }
    }

    func update(_ edit: (inout Inventory) throws -> Void) {
        do {
            var next = inventory
            try edit(&next)
            try next.save(to: file)
            inventory = next
        } catch { notice = "Could not save changes. Check your selected switches." }
    }

    func discover(host: String? = nil) async {
        guard !busy, pending.isEmpty else { return }
        busy = true
        notice = host == nil ? "Looking for Wemo lights…" : "Checking address…"
        let found = await client.discover(hosts: host.map { [$0] })
        if found.isEmpty {
            notice = "No Wemo lights found. Check Local Network permission or add a private IP manually."
        } else {
            notice = "Found \(found.count) devices."
            update { $0.merge(found) }
        }
        busy = false
        await refresh(rediscover: false)
    }

    func refresh(_ selected: [Light]? = nil, rediscover: Bool = true) async {
        guard !busy else { return }
        if lights.isEmpty && rediscover { await discover(); return }
        let lights = selected ?? self.lights
        if selected == nil && pending.isEmpty {
            circuits = circuits.filter { key, _ in lights.contains { $0.id == key } }
        }
        busy = true

        let reader = client
        await withTaskGroup(of: Circuit.self) { group in
            for light in lights where pending[light.id] == nil {
                group.addTask { await reader.refresh(light) }
            }
            for await result in group {
                circuits[result.light.id] = result
                if result.value != nil { errors.remove(result.light.id) }
            }
        }
        busy = false
        if rediscover && pending.isEmpty && lights.contains(where: {
            circuits[$0.id]?.readings.count != $0.switches.count
        }) { await discover() }
    }

    func apply(_ lights: [Light], on: Bool, level: Int? = nil) async {
        let ids = Set(lights.map(\.id))
        guard !busy, ids.isDisjoint(with: pending.keys) else { return }
        let writer = client
        errors.subtract(ids)
        for light in lights {
            pending[light.id] = Reading(on: on, brightness: level ?? circuits[light.id]?.value?.brightness)
        }
        await withTaskGroup(of: Circuit.self) { group in
            for light in lights {
                group.addTask {
                    do { return try await writer.set(light, on: on, brightness: level) }
                    catch { return await writer.refresh(light) }
                }
            }
            for await latest in group {
                let id = latest.light.id
                circuits[id] = latest
                pending[id] = nil
                if latest.value?.on != on || (level != nil && latest.value?.brightness != level) {
                    errors.insert(id)
                }
            }
        }
    }
}

struct HomeView: View {
    @StateObject private var home = Home()
    @Environment(\.scenePhase) private var phase
    @State private var addresses = false
    @State private var confirm = false
    private var count: Int { home.circuits.values.filter { $0.value?.on == true }.count }
    private var unavailable: Int { home.circuits.values.filter { $0.value == nil }.count }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    HStack {
                        VStack(alignment: .leading, spacing: 7) {
                            Text("WEMO REVIVAL").font(.caption.bold()).tracking(2)
                            Text(home.lights.isEmpty ? "Find lights" : "\(count) lights on")
                                .font(.largeTitle.bold())
                            Text(home.busy ? "Checking lights…" : unavailable > 0 ? "\(unavailable) unavailable" : "Home Wi-Fi")
                                .font(.subheadline)
                        }
                        Spacer()
                        Image(systemName: "house.fill").font(.system(size: 48)).foregroundStyle(.yellow)
                    }
                    .padding(22).foregroundStyle(.white)
                    .background(LinearGradient(colors: [Color(red: 0.06,green: 0.22,blue: 0.24),.teal], startPoint: .leading,endPoint: .trailing), in: RoundedRectangle(cornerRadius: 24))
                    if home.lights.isEmpty {
                        Text(home.notice.isEmpty ? "Looking for lights…" : home.notice)
                        Button("Manage lights") { addresses = true }.disabled(home.busy)
                    } else if unavailable > 0 {
                        Text("Check home Wi-Fi, Local Network permission and device addresses. Pull down to refresh.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    ForEach(home.lights) { light in
                        VStack {
                            LightRow(light: light, circuit: home.circuits[light.id], requested: home.pending[light.id]) { on, level in
                                Task { await home.apply([light], on: on, level: level) }
                            }
                            if home.pending[light.id] == nil && (home.errors.contains(light.id) || home.circuits[light.id]?.value == nil) {
                                HStack {
                                    Text(home.errors.contains(light.id) ? "Change unconfirmed" : "Check connection")
                                    Spacer()
                                    Button("Retry reading") { Task { await home.refresh([light]) } }
                                }.font(.footnote).padding(.horizontal)
                            }
                        }.disabled(home.busy || home.pending[light.id] != nil)
                    }
                    Button { confirm = true } label: {
                        Label("All lights off", systemImage: "power").frame(maxWidth: .infinity).padding(6)
                    }.buttonStyle(.borderedProminent).disabled(home.busy || !home.pending.isEmpty || count == 0)
                }.padding()
            }
            .background(Color.secondary.opacity(0.07))
            .navigationTitle("My home")
            .toolbar {
                Button { Task { await home.refresh() } } label: { Label("Refresh", systemImage: "arrow.clockwise") }
                    .disabled(home.busy)
                Button { addresses = true } label: { Label("Manage lights", systemImage: "gearshape") }
                    .disabled(home.busy || !home.pending.isEmpty)
            }
            .sheet(isPresented: $addresses, onDismiss: { Task { await home.refresh(rediscover: false) } }) { ManageLights(home: home) }
            .refreshable { await home.refresh() }
            .task { await home.refresh() }
            .onChange(of: phase) { _, state in
                if state == .active && !addresses { Task { await home.refresh() } }
            }
            .confirmationDialog("Turn off all \(home.lights.count) lights?", isPresented: $confirm, titleVisibility: .visible) {
                Button("Turn off all lights", role: .destructive) {
                    Task { await home.apply(home.lights, on: false) }
                }
            }
        }.tint(.teal)
    }
}

struct LightRow: View {
    let light: Light
    let circuit: Circuit?
    let requested: Reading?
    let send: (Bool, Int?) -> Void
    @State private var draft: Double?
    var value: Reading? { requested ?? circuit?.value }
    var status: String {
        if requested != nil { return "Updating…" }
        if circuit == nil { return "Checking…" }
        if circuit?.conflict == true { return "Switches disagree" }
        guard let value else { return "Unavailable" }
        let state = value.on ? "On" : "Off"
        if light.switches.count == 2 { return state + (circuit?.readings.count == 2 ? " · 2 switches" : " · 1 switch reachable") }
        return state
    }
    var body: some View {
        VStack {
            Toggle(isOn: Binding(get: { value?.on == true }, set: { send($0, nil) })) {
                HStack(spacing: 14) {
                    Image(systemName: light.symbol).font(.title2).frame(width: 44,height: 44)
                        .background(value?.on == true ? Color.yellow.opacity(0.35) : Color.secondary.opacity(0.12), in: Circle())
                    VStack(alignment: .leading) {
                        Text(light.name).font(.headline)
                        Text(status).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }.toggleStyle(.switch).disabled(value == nil)
            if light.dimmable, let level = value?.brightness {
                HStack {
                    Image(systemName: "sun.max")
                    Slider(value: Binding(get: { draft ?? Double(max(1,level)) }, set: { draft = $0 }),
                           in: 1...100, step: 1) { editing in
                        if !editing, let amount = draft { draft = nil; send(true,Int(amount)) }
                    }.accessibilityLabel(light.name + " brightness")
                    Text("\(Int(draft ?? Double(level)))%").monospacedDigit().font(.caption)
                }.disabled(value?.on != true)
            }
        }.padding().background(.background, in: RoundedRectangle(cornerRadius: 20))
    }
}

struct ManageLights: View {
    @ObservedObject var home: Home
    @Environment(\.dismiss) var dismiss
    @State private var ip = ""
    @State private var first = ""
    @State private var second = ""
    @State private var groupName = ""
    @State private var rename: SwitchAddress?
    @State private var alias = ""
    @State private var forget: SwitchAddress?

    private var available: [SwitchAddress] {
        home.inventory.devices.filter { device in
            !device.dimmable && !home.inventory.pairs.contains { $0.ids.contains(device.id) }
        }
    }
    private func picker(_ label: String, _ selection: Binding<String>) -> some View {
        Picker(label, selection: selection) {
            Text("Choose").tag("")
            ForEach(available) { d in
                Text("\(home.inventory.name(d)) · \(d.host)").tag(d.id)
            }
        }
    }
    var body: some View {
        NavigationStack {
            Form {
                Section("Home Wi-Fi") {
                    Button("Find lights") { Task { await home.discover() } }
                    if !home.notice.isEmpty { Text(home.notice).font(.footnote) }
                    TextField("Private IPv4 address", text: $ip)
                        .keyboardType(.numbersAndPunctuation)
                    Button("Add by address") { Task { await home.discover(host: ip) } }
                        .disabled(!SwitchAddress.isPrivate(ip))
                }
                Section("Shared lights") {
                    ForEach(home.inventory.pairs) { pair in
                        HStack {
                            Text(pair.name)
                            Spacer()
                            Button("Ungroup") { home.update { $0.pairs.removeAll { $0.id == pair.id } } }
                        }
                    }
                    if available.count >= 2 {
                        Text("Only group two switches wired to the same light. The first is preferred for control.")
                            .font(.footnote)
                        picker("First switch", $first)
                        picker("Second switch", $second)
                        TextField("Shared light name", text: $groupName)
                        Button("Group switches") {
                            home.update { try $0.group(Pair(name: groupName, ids: [first,second])) }
                            first = ""; second = ""; groupName = ""
                        }.disabled(first.isEmpty || second.isEmpty || first == second ||
                                   groupName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                Section("Devices · tap to rename locally") {
                    ForEach(home.inventory.devices) { device in
                        Button {
                            alias = home.inventory.aliases[device.id] ?? ""
                            rename = device
                        } label: {
                            VStack(alignment: .leading) {
                                Text(home.inventory.name(device))
                                Text("\(device.host) · \(device.id.suffix(6))").font(.caption).foregroundStyle(.secondary)
                            }
                        }.swipeActions {
                            Button("Forget", role: .destructive) { forget = device }
                        }
                    }
                }
            }
            .disabled(home.busy)
            .navigationTitle("Manage lights")
            .toolbar { Button("Done") { dismiss() }.disabled(home.busy) }
            .interactiveDismissDisabled(home.busy)
            .alert("Local name", isPresented: Binding(get: { rename != nil }, set: { if !$0 { rename = nil } }), presenting: rename) { device in
                TextField(device.name, text: $alias)
                Button("Cancel", role: .cancel) {}
                Button("Save") {
                    let text = alias.trimmingCharacters(in: .whitespacesAndNewlines)
                    home.update { $0.aliases[device.id] = text.isEmpty ? nil : text }
                }
            } message: { _ in Text("Leave empty to use the name reported by the device.") }
            .confirmationDialog("Forget this device and remove its local grouping?", isPresented: Binding(get: { forget != nil }, set: { if !$0 { forget = nil } }), titleVisibility: .visible, presenting: forget) { device in
                Button("Forget", role: .destructive) {
                    first = ""; second = ""
                    home.update { $0.remove(device.id) }
                }
            }
        }
    }
}
