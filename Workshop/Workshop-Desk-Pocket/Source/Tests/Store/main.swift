import Foundation
let root = URL(fileURLWithPath: CommandLine.arguments[1],isDirectory:true)
let photo = root.appendingPathComponent("photo.json")
let incoming = root.appendingPathComponent("candidate.json")
let bag = CameraBagStore(folder:root.appendingPathComponent("Personal"))
let other = CameraBagStore(folder:root.appendingPathComponent("Reader"))
let recipe = try Data(contentsOf:incoming)
let original = try RecipeRevision(recipe)

func verify(_ store: CameraBagStore, count: Int, skipped: Int = 0) throws {
    let payload = try JSONSerialization.jsonObject(with: Data(store.contents().utf8)) as! [String:Any]
    let rows = payload["rows"] as! [[String:Any]]
    precondition(rows.count == count && payload["skipped"] as! Int == skipped)
}
switch CommandLine.arguments[2] {
case "new":
    _ = try bag.apply("add",input:recipe)
    _ = try bag.apply("add",input:original.data)
    try verify(bag,count:1)
    try verify(other,count:0)
    // Keep the validated, versioned settings alongside the synthetic print.
    try original.data.write(to:photo,options:.withoutOverwriting)
case "restart":
    try verify(bag,count:1)
    var obj = try JSONSerialization.jsonObject(with:recipe) as! [String:Any]
    obj["grain"] = 3
    _ = try bag.apply("add",input:JSONSerialization.data(withJSONObject:obj))
    try verify(bag,count:2)
    try Data("{".utf8).write(to:bag.folder.appendingPathComponent("damaged.json"))
    try verify(bag,count:2,skipped:1)
    _ = try bag.apply("remove",input:recipe)
    try verify(bag,count:1,skipped:1)
case "restore":
    try verify(bag,count:1,skipped:1)
    let recovered = try RecipeRevision(Data(contentsOf:photo))
    precondition(recovered.id == original.id)
    let tile = Array(repeating:[45,73,146,255,221,193,75,255] as [UInt8],count:1000*12).flatMap { $0 }
    let base = try WorkshopPrint(rgba:tile,width:1000,height:24)
    let old = try base.render(WorkshopRecipe(json:recipe))
    let reopened = try base.render(WorkshopRecipe(json:recovered.data))
    precondition(old == reopened)
    try verify(other,count:0)
    let reviewed = try Data(contentsOf:root.appendingPathComponent("reviewed.json"))
    let approved = try RecipeRevision(reviewed)
    precondition(approved.id == original.id)
    _ = try other.apply("add",input:reviewed)
    try verify(other,count:1)
    print("PASS. Duplicate, restart, same-name edit, damaged neighbour, remove, snapshot and separate bag.")
default: exit(2)
}
