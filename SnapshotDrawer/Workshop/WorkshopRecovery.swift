/// The native controller may outlive the WebKit renderer. Never replay a shutter
/// (including a test fixture) when restoring an editor after memory pressure.
struct WorkshopRecovery {
    enum Destination: Equatable {
        case wait, reload, exit(drawer: Bool)
    }
    private(set) var terminated = false
    private(set) var exited = false
    private(set) var reloaded = false
    var lastRecipe: String?
    var sampleSaved: Bool?
    var leavingForDrawer = false

    mutating func lostPage() { terminated = true }

    mutating func exit(drawer: Bool) -> Destination {
        guard !exited else {return .wait}
        exited = true
        return .exit(drawer:drawer)
    }

    mutating func resume(busy: Bool) -> Destination {
        guard terminated, !busy, !exited, !leavingForDrawer else {return .wait}
        if sampleSaved == true {return exit(drawer:true)}
        guard !reloaded else {return exit(drawer:false)}
        terminated = false
        reloaded = true
        return .reload
    }
}
