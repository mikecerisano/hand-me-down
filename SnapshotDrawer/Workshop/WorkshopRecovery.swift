/// The native controller may outlive the WebKit renderer. Never replay a shutter
/// (including a test fixture) when restoring an editor after memory pressure.
struct WorkshopRecovery {
    enum Destination: Equatable {
        case wait, reload, exit(drawer: Bool)
    }
    private(set) var terminated = false
    private(set) var exited = false
    private(set) var reloaded = false
    private(set) var lastRecipe: String?
    /// The camera `lastRecipe` was opened from.
    private(set) var lastOrigin: String?
    var leavingForDrawer = false

    mutating func didSave(_ request: [String: String]) {
        // Adding a camera from the catalogue can happen without opening it.
        // Only a draft write identifies the active workbench.
        if request["action"] == "draft", let recipe = request["recipe"] {
            lastRecipe = recipe
            lastOrigin = request["origin"]
        }
    }

    mutating func lostPage() { terminated = true }

    mutating func exit(drawer: Bool) -> Destination {
        guard !exited else {return .wait}
        exited = true
        return .exit(drawer:drawer)
    }

    mutating func resume(busy: Bool) -> Destination {
        guard terminated, !busy, !exited, !leavingForDrawer else {return .wait}
        guard !reloaded else {return exit(drawer:false)}
        terminated = false
        reloaded = true
        return .reload
    }
}
