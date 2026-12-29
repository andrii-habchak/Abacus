import AbacusDomain
import Foundation
import Testing

@testable import AbacusFeatures

/// N6: the cleared marks an edit keeps and the warning for a bank-confirmed row (R-CLR-3, R-CLR-4).
@MainActor
@Suite("Editor · cleared (N6)")
struct EditorClearedTests {
  @Test("R-CLR-3: an edit keeps the mark with its account, also when an income becomes a transfer to it; a copy starts uncleared")
  func followsAccount() async throws {
    let id = PreviewData.id(411)
    let h = EditorHarness(.edit(id))
    var stored = try #require(try await h.store.transactions.transaction(id)).txn
    stored.isCleared = true
    let bank = stored.accountID
    try await h.store.transactions.save(stored, lines: [])
    await h.model.load()
    let other = try #require(
      h.model.reference.accounts.first { $0.id != bank && $0.currency == h.model.reference.account(bank)?.currency })
    h.model.type = .transfer
    h.model.fromID = other.id
    h.model.toID = bank
    #expect(await h.model.save() == .saved(id))
    let transfer = try #require(try await h.store.transactions.transaction(id)).txn
    #expect(transfer.toAccountID == bank && !transfer.isCleared && transfer.isToCleared)

    let copy = await EditorHarness.loaded(.edit(PreviewData.id(411)))
    copy.model.duplicate()
    #expect(copy.model.clearedWarning == nil)
  }

  @Test("R-CLR-3: changing the amount of a bank-confirmed row shows the warning and keeps the flag")
  func warning() async throws {
    let id = PreviewData.id(411)
    let h = EditorHarness(.edit(id))
    var stored = try #require(try await h.store.transactions.transaction(id)).txn
    stored.isCleared = true
    try await h.store.transactions.save(stored, lines: [])
    await h.model.load()
    #expect(h.model.clearedWarning == nil)
    h.model.note = "changed"  // a note does not warn
    #expect(h.model.clearedWarning == nil)
    h.model.amountText = "1.23"
    #expect(h.model.clearedWarning?.contains("confirmed by the bank") == true)
    #expect(await h.model.save() == .saved(id))
    #expect(try await h.store.transactions.transaction(id)?.txn.isCleared == true)
  }
}
