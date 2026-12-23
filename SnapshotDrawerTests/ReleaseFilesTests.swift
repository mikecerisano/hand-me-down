import Foundation
import Testing

/// The privacy manifest as it ships in the app.
private func privacyManifest() throws -> [String: Any] {
    let url = try #require(Bundle.main.url(forResource: "PrivacyInfo", withExtension: "xcprivacy"))
    let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil)
    return try #require(plist as? [String: Any])
}

/// Submitted designs and bag adds both reach our server and stay there.
@Test func privacyManifestDeclaresWhatTheWorkshopSends() throws {
    let manifest = try privacyManifest()
    let rows = try #require(manifest["NSPrivacyCollectedDataTypes"] as? [[String: Any]])
    let types = Set(rows.compactMap { $0["NSPrivacyCollectedDataType"] as? String })
    #expect(types == ["NSPrivacyCollectedDataTypeOtherUserContent", "NSPrivacyCollectedDataTypeProductInteraction"])
    for row in rows {
        #expect(row["NSPrivacyCollectedDataTypeLinked"] as? Bool == true)
        #expect(row["NSPrivacyCollectedDataTypeTracking"] as? Bool == false)
        let purposes = try #require(row["NSPrivacyCollectedDataTypePurposes"] as? [String])
        #expect(purposes.contains("NSPrivacyCollectedDataTypePurposeAppFunctionality"))
    }
    #expect(manifest["NSPrivacyTracking"] as? Bool == false)
}

/// C617.1 covers our own storage. 3B52.1 covers a backup folder someone picks.
@Test func privacyManifestCoversPickedBackupFolders() throws {
    let rows = try #require(try privacyManifest()["NSPrivacyAccessedAPITypes"] as? [[String: Any]])
    let files = try #require(rows.first {
        $0["NSPrivacyAccessedAPIType"] as? String == "NSPrivacyAccessedAPICategoryFileTimestamp"
    })
    let reasons = try #require(files["NSPrivacyAccessedAPITypeReasons"] as? [String])
    #expect(Set(reasons) == ["C617.1", "3B52.1"])
}

/// E174.1 covers checking for room before writing. A restore does, and an upload without it is refused.
@Test func privacyManifestCoversCheckingForRoom() throws {
    let rows = try #require(try privacyManifest()["NSPrivacyAccessedAPITypes"] as? [[String: Any]])
    let space = try #require(rows.first {
        $0["NSPrivacyAccessedAPIType"] as? String == "NSPrivacyAccessedAPICategoryDiskSpace"
    })
    #expect(space["NSPrivacyAccessedAPITypeReasons"] as? [String] == ["E174.1"])
}
