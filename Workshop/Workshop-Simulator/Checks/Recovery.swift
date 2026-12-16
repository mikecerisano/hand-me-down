for drawer in [false,true] {
    var state = WorkshopRecovery()
    state.lostPage()
    precondition(state.resume(busy:true) == .wait)
    state.leavingForDrawer=drawer
    if drawer {
        precondition(state.resume(busy:false) == .wait)
        precondition(state.exit(drawer:true) == .exit(drawer:true))
        precondition(state.exit(drawer:false) == .wait)
    } else {
        precondition(state.resume(busy:false) == .reload)
        precondition(state.resume(busy:false) == .wait)
        state.lostPage()
        precondition(state.resume(busy:false) == .exit(drawer:false))
    }
}
for saved in [false,true] {
    var state = WorkshopRecovery()
    state.lastRecipe = "sample"
    state.lostPage()
    precondition(state.resume(busy:true) == .wait)
    state.sampleSaved=saved
    precondition(state.resume(busy:false) == (saved ? .exit(drawer:true) : .reload))
    precondition(state.lastRecipe=="sample")
    precondition(state.resume(busy:false) == .wait)
}
print("Renderer eviction: back, drawer, repeat loss, save success and failure passed")
