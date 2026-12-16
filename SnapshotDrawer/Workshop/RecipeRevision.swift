import Foundation
import CryptoKit

/// Only active camera settings live in this store. A future photo record must
/// retain its own validated copy, independent of the bag or the public index.
struct RecipeRevision: Sendable {
    let id: String
    let data: Data

    init(_ input: Data) throws {
        _ = try WorkshopRecipe(json: input)
        let object = try JSONSerialization.jsonObject(with: input)
        data = try JSONSerialization.data(withJSONObject: object, options:[.sortedKeys,.withoutEscapingSlashes])
        id = SHA256.hash(data:data).map { String(format:"%02x",$0) }.joined()
    }
}
