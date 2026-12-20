#if targetEnvironment(simulator)
import Foundation
import StoreKit
import StoreKitTest
import Testing
@testable import SnapshotDrawer

/// Test-only store rehearsal. Neither the catalogue nor the transaction simulator
/// is linked into the app. Run on a disposable simulator with TEST_RUNNER_HMD_LOCAL_STORE=1.
@MainActor @Suite(.serialized) struct PackStoreTests {
    private enum Offer: String, CaseIterable {
        case cinema = "app.snapshotdrawer.pack.cinema"
        case mixtape = "app.snapshotdrawer.pack.mixtape"

        var groups: Set<CameraPack> {
            switch self {
            case .cinema: [.cinema]
            case .mixtape: [.professional, .digicam, .analog, .instant, .experimental]
            }
        }

        var cameraIDs: Set<String> {
            Set(PackCamera.allCases.filter { groups.contains($0.pack) }.map(\.rawValue))
        }
    }

    @Test func offersCoverExactlyTheTenExtraCameras() {
        let cinema = Offer.cinema.cameraIDs
        let mixtape = Offer.mixtape.cameraIDs
        #expect(cinema.count == 5 && mixtape.count == 5)
        #expect(cinema.isDisjoint(with: mixtape))
        #expect(cinema.union(mixtape) == Set(PackCamera.allCases.map(\.rawValue)))
        #expect(CameraLineup.standard.packs.isEmpty)
        #expect(CameraLineup.beta.packs == Set(CameraPack.allCases))
    }

    private func restoredLineup() async -> CameraLineup {
        var packs = Set<CameraPack>()
        for await result in Transaction.currentEntitlements {
            guard case .verified(let transaction) = result,
                  transaction.environment == .xcode, transaction.revocationDate == nil,
                  transaction.productType == .nonConsumable,
                  let offer = Offer(rawValue: transaction.productID) else { continue }
            packs.formUnion(offer.groups)
        }
        return CameraLineup(showsAllIncluded: false, packs: packs, selection: .camera)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["HMD_LOCAL_STORE"] == "1"))
    func simulatedPurchaseRestoreAndRefund() async throws {
        let session = try SKTestSession(contentsOf: fixture("CameraPacks.storekit"))
        session.resetToDefaultState()
        session.disableDialogs = true
        session.clearTransactions()
        defer {
            session.clearTransactions()
            session.resetToDefaultState()
        }

        let ids = Offer.allCases.map(\.rawValue)
        let products = try await Product.products(for: ids)
        #expect(Set(products.map(\.id)) == Set(ids))
        for product in products {
            #expect(product.type == .nonConsumable)
            #expect(product.price == Decimal(99) / 100)
            #expect(!product.displayPrice.isEmpty)
        }
        let suite = "pack-rehearsal-\(UUID())"
        let store = try #require(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }
        func reopenedBag() async -> Set<String> {
            let bag = Finds(defaults: store, lineup: await restoredLineup())
            return Set(bag.carried.map(\.id))
        }
        let starter = Set(Finds.starting)
        #expect(await reopenedBag() == starter)
        let cinema = try await session.buyProduct(identifier: Offer.cinema.rawValue)
        try #require(cinema.environment == .xcode)
        await cinema.finish()
        #expect(await reopenedBag() == starter.union(Offer.cinema.cameraIDs))
        let mixtape = try await session.buyProduct(identifier: Offer.mixtape.rawValue)
        try #require(mixtape.environment == .xcode)
        await mixtape.finish()
        #expect(await reopenedBag() == starter.union(Offer.cinema.cameraIDs).union(Offer.mixtape.cameraIDs))
        // A successful refund request can precede the entitlement change.
        // Require the complete next bag before issuing another request.
        func refund(_ purchase: Transaction, remaining: Set<String>) async throws {
            try session.refundTransaction(identifier: UInt(purchase.id))
            let deadline = ContinuousClock.now + .seconds(5)
            var current = await reopenedBag()
            while current != remaining && ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(100))
                current = await reopenedBag()
            }
            try #require(current == remaining)
        }
        try await refund(cinema, remaining: starter.union(Offer.mixtape.cameraIDs))
        try await refund(mixtape, remaining: starter)
    }
}
#endif
