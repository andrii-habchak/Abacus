import AbacusDomain
import AbacusFX
import AbacusStore
import Foundation
import SQLiteData
import Testing

@testable import AbacusFeatures

/// R-TX-8 (N10): "Add Deel transaction" in the editor, on the SQLite store. Synthetic data only.
@MainActor
@Suite("Editor · Add Deel transaction (N10)")
struct PayoutEditorTests {
  nonisolated static let salaryID = PreviewData.id(700)
  let database: any DatabaseWriter

  init() throws {
    database = try AbacusDatabase.open(at: nil)
    try database.write { db in
      try db.seed {
        PreviewData.pkoGroup
        PreviewData.pkoUSD
        PreviewData.pkoPersonal
        for category in PreviewData.categories { category }
        Txn(
          id: Self.salaryID, type: .income, occurredAt: PreviewData.at("2026-10-10", "11:30"),
          accountID: PreviewData.pkoUSD.id, amountMinor: 5_000_00, categoryID: PreviewData.id(251), payee: "ACME INC",
          source: .pko, isCleared: true)
      }
    }
  }

  func model(_ id: Txn.ID = salaryID) async -> TransactionEditorModel {
    var dependencies = TransactionEditorDependencies(
      transactions: SQLiteTxnRepository(database: database), accounts: SQLiteAccountRepository(database: database),
      categories: SQLiteCategoryRepository(database: database), events: SQLiteEventRepository(database: database),
      rules: SQLiteRuleRepository(database: database), settings: SQLiteSettingsRepository(database: database),
      converter: RateTable.transactionsPreview)
    dependencies.payouts = SQLitePayoutRepository(database: database)
    let model = TransactionEditorModel(mode: .edit(id), dependencies: dependencies)
    await model.load()
    return model
  }

  @Test("R-TX-8: the window is prefilled and lists what Create does; Create closes the editor as saved")
  func createFlow() async throws {
    let model = await model()
    #expect(model.showsAddPayout && model.canUsePayout && model.payoutLinkText == nil)
    model.beginPayout()
    let window = try #require(model.payout)
    // No USD account but the bank's: a new "Deel" one is offered and chosen.
    #expect(window.account == .new(name: "Deel") && window.accountOptions.map(\.label) == ["New account “Deel” · USD"])
    #expect(window.feeText == "25" && window.feeCategoryID == PreviewData.id(213))
    #expect(window.occurredAt == model.occurredAt)
    #expect(window.previewLines == [
      "+$5,025.00 income on Deel (Salary)", "This transaction becomes a $5,000.00 transfer Deel → PKO USD",
      "−$25.00 fee on Deel (Fees)",
    ])
    #expect(window.balanceNote == "The balance of PKO USD does not change.")

    #expect(await model.createPayout() == .saved(Self.salaryID))
    #expect(model.payout == nil)
  }

  @Test("R-TX-8: Create waits for a valid fee, a fee category and an account")
  func validation() async throws {
    let other = Account(id: PreviewData.id(150), name: "Savings USD", currency: .USD, kind: .savings, openingDate: PreviewData.at("2026-01-01"))
    try await database.write { try Account.insert { other }.execute($0) }
    let model = await model()
    model.beginPayout()
    let window = try #require(model.payout)
    // Another USD account exists and none looks like the platform: ask.
    #expect(window.account == nil && window.issue == .invalidAccount && !window.canCreate)
    #expect(window.accountOptions.count == 2 && window.previewLines.isEmpty)
    window.account = .existing(other.id)
    #expect(window.canCreate)
    window.feeText = "x"
    #expect(window.issue == .invalidFee)
    window.feeText = "30"
    window.feeCategoryID = nil
    #expect(window.issue == .feeCategoryRequired)
    window.feeText = "0"
    #expect(window.canCreate && window.previewLines.count == 2)
    #expect(try await database.read { try Txn.fetchCount($0) } == 1)
  }

  @Test("R-TX-8: unsaved edits have to be saved first; only a stored salary offers the button")
  func visibility() async throws {
    let model = await model()
    model.note = "changed"
    #expect(model.showsAddPayout && !model.canUsePayout && model.payoutHint == "Save your changes first")
    model.beginPayout()
    #expect(model.payout == nil)
    model.note = ""
    #expect(model.canUsePayout && model.payoutHint == nil)
    model.duplicate()
    #expect(!model.showsAddPayout)
  }

  @Test("R-TX-8: a salary with fees or split lines explains why it cannot be connected")
  func refusal() async throws {
    let fee = AttachedRecord(txnID: Self.salaryID, categoryID: PreviewData.id(213), amountMinor: 1_00)
    try await database.write { try AttachedRecord.insert { fee }.execute($0) }
    let model = await model()
    #expect(model.showsAddPayout)
    model.beginPayout()
    #expect(model.payout == nil && model.errorMessage == PayoutError.attachedRecords.message)
  }

  @Test("R-TX-8: a row changed behind the window is refused there")
  func changedMeanwhile() async throws {
    let model = await model()
    model.beginPayout()
    try await database.write { try Txn.find(Self.salaryID).update { $0.note = "elsewhere" }.execute($0) }
    #expect(await model.createPayout() == nil)
    #expect(model.payout?.errorMessage == PayoutError.changed.message)
    #expect(try await database.read { try Txn.fetchCount($0) } == 1)
  }

  @Test("R-TX-8: both sides show the link and open each other; saving the transfer keeps it")
  func links() async throws {
    let first = await model()
    first.beginPayout()
    await first.createPayout()

    let model = await model()
    #expect(!model.showsAddPayout && model.isTransfer)
    #expect(model.payoutLinkText == "Payout of the salary on Deel · $5,025.00 · 10 Oct 2026")
    #expect(model.deleteMessage.contains("The salary it pays out stays."))
    await model.openPayoutLink()
    #expect(model.isLoaded && model.type == .income && model.amountText == "5025.00")
    #expect(model.payoutLinkText == "Paid out by the transfer to PKO USD · $5,000.00 · 10 Oct 2026")
    #expect(!model.showsAddPayout)
    await model.openPayoutLink()
    #expect(model.mode == .edit(Self.salaryID))
    model.note = "March"
    #expect(await model.save() == .saved(Self.salaryID))
    let stored = try await database.read { try Txn.find(Self.salaryID).fetchOne($0) }
    #expect(stored?.payoutOfID != nil && stored?.note == "March" && stored?.isToCleared == true)
  }
}

/// R-TX-8: categories and accounts recognised by name.
@Suite("Payout names (N10)")
struct PayoutRulesTests {
  @Test("R-TX-8: Salary in any case and its subcategories; an expense category of that name does not count")
  func salary() {
    let salary = AbacusDomain.Category(name: " SALARY ", kind: .income)
    let bonus = AbacusDomain.Category(name: "Bonus", kind: .income, parentID: salary.id)
    let other = AbacusDomain.Category(name: "Other income", kind: .income)
    let expense = AbacusDomain.Category(name: "Salary", kind: .expense)
    let all = [salary, bonus, other, expense]
    #expect(all.map { PayoutRules.isSalary($0.id, in: all) } == [true, true, false, false])
    #expect(!PayoutRules.isSalary(nil, in: all))
  }

  @Test("R-TX-8: bank fees win over general fees; archived ones are skipped")
  func fees() {
    let fees = AbacusDomain.Category(name: "Fees", kind: .expense)
    var bank = AbacusDomain.Category(name: "Bank fees", kind: .expense)
    #expect(PayoutRules.feeCategory(in: [fees, bank]) == bank.id)
    bank.isArchived = true
    #expect(PayoutRules.feeCategory(in: [fees, bank]) == fees.id)
    #expect(PayoutRules.feeCategory(in: []) == nil)
  }
}
