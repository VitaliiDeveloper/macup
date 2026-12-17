import Foundation

/// What a run says with --events, and the data behind the new fields of its result (docs/events.md).
extension Run {
    /// The parts of this run, in order: what its tasks look at.
    func plannedParts() -> [String] {
        var parts: [String] = []
        if ["check.system", "check.disk", "check.memory", "check.cpu", "check.battery", "check.crashes"].contains(where: task) { parts.append("mac") }
        if task("check.security") { parts.append("protection") }
        if wantsUpdates, Tasks.all.contains(where: { $0.group == "update" && task($0.id) }) || task("check.macos_updates") { parts.append("updates") }
        if (wantsCleanup && Tasks.all.contains { $0.group == "clean" && taskAllowed($0.id) }) || task("check.startup") { parts.append("cleanup") }
        return parts
    }

    func startEvent() {
        events?.send("{\"event\":\"start\",\"version\":\"\(Env.version)\",\"mode\":\"\(mode)\",\"date\":\"\(Run.date("%Y-%m-%d %H:%M"))\","
                     + "\"parts\":\(JSON.texts(parts))}")
    }

    /// The body is the part; without --events, or when this run has no such part, it only runs.
    func inPart(_ name: String, _ body: () -> Void) {
        guard let events, parts.contains(name) else { return body() }
        events.send("{\"event\":\"part\",\"part\":\"\(name)\",\"state\":\"started\"}")
        body()
        var done = "{\"event\":\"part\",\"part\":\"\(name)\",\"state\":\"done\""
        switch name {
        case "updates": done += ",\"sources\":\(sourcesJSON),\"not_compared\":\(JSON.texts(notCompared))"
        case "protection", "cleanup": done += ",\"unseen\":\(JSON.texts(unseen.filter { $0.part == name }.map(\.what)))"
        default: break
        }
        events.send(done + "}")
    }

    /// One thing looked at.
    func look(_ id: String, _ state: Health.State, _ values: [(String, Health.Value)] = []) {
        let item = Health(id: id, part: Health.parts[id] ?? "mac", state: state, values: values)
        health.append(item)
        events?.send("{\"event\":\"health\"," + item.json.dropFirst())
    }

    func found(_ update: UpdateItem) {
        updateItems.append(update)
        events?.send("{\"event\":\"update\"," + update.json.dropFirst())
    }

    /// macos, app_store or app: ok, offline, unavailable, or off when this run leaves it out. Only in a run with an updates
    /// part: the result says what its part lines said.
    func source(_ source: String, _ state: String) {
        if parts.contains("updates") { updateSources[source] = state }
    }

    /// What macOS hid for want of Full Disk Access, in a part this run has.
    func unseen(_ what: String, part: String) {
        if parts.contains(part), !unseen.contains(where: { $0.what == what }) { unseen.append((part, what)) }
    }

    /// A check is measuring what a task can clean.
    func measuring(_ task: String, _ name: String = "") {
        guard let events, arguments.dry, taskAllowed(task) else { return }
        let line = "{\"event\":\"measuring\",\"task\":\"\(task)\",\"name\":\"\(JSON.text(name))\"}"
        guard line != lastMeasuring else { return }
        lastMeasuring = line
        events.send(line)
    }

    static let sourceOrder = ["macos", "app_store", "app"]

    var sourcesJSON: String {
        "[" + Run.sourceOrder.compactMap { source in updateSources[source].map { "{\"source\":\"\(source)\",\"state\":\"\($0)\"}" } }.joined(separator: ",") + "]"
    }

    /// The fields --events adds to the result.
    var eventFieldsJSON: String {
        ",\"health\":[" + health.map(\.json).joined(separator: ",") + "],\"updates\":\(updatesJSON),\"unseen\":\(JSON.texts(unseen.map(\.what)))"
    }

    /// Also in `macup apps --json`, without --events.
    var updatesJSON: String {
        "{\"items\":[" + updateItems.map(\.json).joined(separator: ",") + "],\"sources\":\(sourcesJSON),\"not_compared\":\(JSON.texts(notCompared)),"
            + "\"apps\":[" + apps.map { $0.app.json($0.answer) }.joined(separator: ",") + "]}"
    }
}
