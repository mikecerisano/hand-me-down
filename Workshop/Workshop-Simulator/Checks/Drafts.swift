func draftChecks() throws {
    let store=WorkshopDrafts(root:FileManager.default.temporaryDirectory.appending(path:"handmade-"+UUID().uuidString))
    defer {try? FileManager.default.removeItem(at:store.root)}
    let a=UUID(), b=UUID()
    let first=Data("first".utf8), second=Data("second".utf8)
    try store.store(first,in:a)
    try store.store(first,in:b)
    try store.store(second,in:a)
    do {try store.remove(a,matching:first);preconditionFailure()} catch CocoaError.fileWriteFileExists {}
    let reloaded=try WorkshopDrafts(root:store.root).entries()
    precondition(reloaded.count==2 && reloaded.first{$0.id==a}?.data==second)
    try store.remove(a,matching:second)
    let left=try store.entries()
    precondition(left.count==1 && left[0].id==b && left[0].data==first)
    try store.remove(b,matching:first)
    let last=try store.entries()
    precondition(last.isEmpty)
    print("Draft files: independent identical designs, relaunch, stale removal and discard passed")
}
try draftChecks()
