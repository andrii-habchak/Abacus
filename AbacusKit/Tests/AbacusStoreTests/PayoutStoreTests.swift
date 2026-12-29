import AbacusDomain
import AbacusStore
import Foundation
import SQLiteData
import Testing

/// R-TX-8 (N10): a salary paid out by a payroll platform. Synthetic data only.
@Suite("Payout of a salary (N10)")
struct PayoutStoreTests {
  typealias F = StoreFixture

  static let firma = Account(id: F.id(40), name: "Firma USD", currency: .USD, kind: .bank, openingBalanceMinor: 100_00, openingDate: F.at("2026-01-01", "00:00"), position: 3)
  static let deel = Account(id: F.id(41), name: "Deel", currency: .USD, kind: .bank, openingDate: F.at("2026-01-01", "00:00"), position: 4)
  static let bonus = AbacusDomain.Category(id: F.id(22), name: "Bonus", kind: .income, parentID: F.salary.id, position: 2)

  let f: F
  var payouts: SQLitePayoutRepository { SQLitePayoutRepository(database: f.database, calendar: F.calendar) }

  init() throws {
    f = try F()
    try f.seedBasics()
    try f.database.write { db in
      try db.seed {
        Self.firma
        Self.deel
        Self.bonus
      }
    }
  }

  /// A cleared, imported salary of $5,000.00 on Firma USD.
  static func salary(_ n: Int = 100, category: UUID? = F.salary.id, account: Account = firma) -> Txn {
    Txn(
      id: F.id(n), type: .income, occurredAt: F.at("2026-03-05"), accountID: account.id, amountMinor: 5_000_00,
      categoryID: category, payee: "ACME INC", note: "March", eventID: F.trip.id, source: .pko,
      createdAt: F.at("2026-03-06"), bookedDay: "2026-03-06", isCleared: true)
  }

  func stored(_ id: UUID) async throws -> TxnWithLines { try #require(try await f.txns.transaction(id)) }

  func request(_ id: UUID, account: PayoutAccount = .existing(deel.id), fee: Int64 = 25_00, feeCategory: UUID? = F.fees.id, day: String = "2026-03-05") async throws -> PayoutRequest {
    PayoutRequest(income: try await stored(id).txn, account: account, feeMinor: fee, feeCategoryID: feeCategory, occurredAt: F.at(day))
  }

  @discardableResult
  func converted(_ txn: Txn = salary()) async throws -> PayoutResult {
    try await f.insert(txn)
    return try await payouts.createPayout(request(txn.id))
  }

  func balance(_ account: Account) async throws -> Int64? {
    try await f.accounts.balances(asOf: Day("2026-12-31")!)[account.id]
  }

  // MARK: Create

  @Test("R-TX-8: the salary lands on the platform with the fee added; the bank row becomes its payout in place")
  func create() async throws {
    let before = Self.salary()
    try await f.insert(before)
    let result = try await payouts.createPayout(request(before.id, day: "2026-03-03"))
    #expect(result.transferID == before.id)

    let income = try await stored(result.incomeID)
    #expect(income.lines.isEmpty)
    #expect(income.txn.type == .income && income.txn.accountID == Self.deel.id && income.txn.amountMinor == 5_025_00)
    #expect(income.txn.categoryID == F.salary.id && income.txn.payee == "ACME INC" && income.txn.eventID == F.trip.id)
    #expect(income.txn.occurredAt == F.at("2026-03-03") && !income.txn.isCleared && income.txn.importBatchID == nil)

    let transfer = try await stored(before.id)
    var expected = before
    expected.type = .transfer
    expected.accountID = Self.deel.id
    expected.toAccountID = Self.firma.id
    expected.toAmountMinor = 5_000_00
    expected.categoryID = nil
    expected.isCleared = false
    expected.isToCleared = true
    expected.payoutOfID = result.incomeID
    #expect(transfer.txn == expected)
    #expect(transfer.lines.map(\.amountMinor) == [25_00])
    #expect(transfer.lines.first?.kind == .expense && transfer.lines.first?.categoryID == F.fees.id)
  }

  @Test("R-TX-8: the platform balance is unchanged by the pair and the bank balance is the same to the cent")
  func balances() async throws {
    try await f.insert(Self.salary())
    let bank = try await balance(Self.firma)
    let platform = try await balance(Self.deel)
    #expect(bank == 5_100_00 && platform == 0)
    try await payouts.createPayout(request(F.id(100)))
    #expect(try await balance(Self.firma) == bank)
    #expect(try await balance(Self.deel) == platform)
  }

  @Test("R-TX-8: monthly income becomes payout + fee and expenses gain the fee")
  func reports() async throws {
    try await f.insert(Self.salary())
    let month = Month(year: 2026, month: 3)
    let before = try await f.reports.monthlySpending(month)
    #expect(before.income.map(\.amountMinor) == [5_000_00] && before.expenses.isEmpty)
    try await payouts.createPayout(request(F.id(100)))
    let after = try await f.reports.monthlySpending(month)
    #expect(after.income.map(\.amountMinor) == [5_025_00] && after.income.first?.categoryID == F.salary.id)
    #expect(after.expenses.map(\.amountMinor) == [25_00] && after.expenses.first?.categoryID == F.fees.id)
  }

  @Test("R-TX-8: Create can open the platform account; account and fee category are remembered")
  func newAccount() async throws {
    try await f.database.write { try Account.find(Self.deel.id).delete().execute($0) }
    try await f.insert(Self.salary())
    let offer = try #require(try await payouts.payoutInfo(for: F.id(100)).offer)
    #expect(offer.accounts.isEmpty && offer.accountID == nil)
    let result = try await payouts.createPayout(request(F.id(100), account: .new(name: "Deel"), feeCategory: F.transport.id))
    let account = try #require(try await f.accounts.accounts(includeArchived: false).first { $0.id == result.accountID })
    #expect(account.name == "Deel" && account.currency == .USD && account.openingBalanceMinor == 0 && account.colorHex != nil)
    #expect(try await balance(account) == 0)

    try await f.insert(Self.salary(101))
    let next = try #require(try await payouts.payoutInfo(for: F.id(101)).offer)
    #expect(next.accountID == account.id && next.feeCategoryID == F.transport.id)
  }

  @Test("R-TX-8: a fee of 0 adds no fee record")
  func noFee() async throws {
    try await f.insert(Self.salary())
    let result = try await payouts.createPayout(request(F.id(100), fee: 0, feeCategory: nil))
    #expect(try await stored(result.incomeID).txn.amountMinor == 5_000_00)
    #expect(try await stored(F.id(100)).lines.isEmpty)
  }

  // MARK: Offer and refusals

  @Test("R-TX-8: offered for Salary and its subcategories on another own account; Deel and Fees are preselected")
  func offered() async throws {
    try await f.insert(Self.salary())
    try await f.insert(Self.salary(101, category: Self.bonus.id))
    for id in [F.id(100), F.id(101)] {
      let offer = try #require(try await payouts.payoutInfo(for: id).offer)
      #expect(offer.accounts.map(\.id) == [Self.deel.id] && offer.accountID == Self.deel.id)
      #expect(offer.feeCategoryID == F.fees.id && offer.refusal == nil && offer.currency == .USD)
    }
    var reversal = Self.salary(105)
    reversal.isRefund = true
    var correction = Self.salary(106)
    correction.isBalanceCorrection = true
    for txn in [
      Self.salary(102, category: F.cashback.id), Self.salary(103, category: nil), Self.salary(104, account: Self.deel),
      reversal, correction,
    ] {
      try await f.insert(txn)
      #expect(try await payouts.payoutInfo(for: txn.id) == PayoutInfo())
    }
  }

  @Test("R-TX-8: refused with a reason: fees or split lines, a pending hold, another original currency")
  func refusals() async throws {
    var hold = Self.salary(101)
    hold.isPendingAtBank = true
    var foreign = Self.salary(102)
    foreign.originalAmountMinor = 4_000_00
    foreign.originalCurrencyCode = "EUR"
    try await f.insert(Self.salary(100), lines: [AttachedRecord(txnID: F.id(100), categoryID: F.fees.id, amountMinor: 1_00)])
    try await f.insert(hold)
    try await f.insert(foreign)
    for (n, error) in [(100, PayoutError.attachedRecords), (101, .pendingAtBank), (102, .foreignCurrency)] {
      #expect(try await payouts.payoutInfo(for: F.id(n)).offer?.refusal == error)
      let before = try await f.txns.transactions(matching: TxnQuery())
      await #expect(throws: error) { try await payouts.createPayout(request(F.id(n))) }
      #expect(try await f.txns.transactions(matching: TxnQuery()) == before)
    }
  }

  @Test("R-TX-8: refused: reversals, corrections, converted rows, changed rows, wrong accounts, a fee without category")
  func invalid() async throws {
    var reversal = Self.salary(101)
    reversal.isRefund = true
    var correction = Self.salary(102)
    correction.isBalanceCorrection = true
    try await f.insert(reversal)
    try await f.insert(correction)
    let done = try await converted()
    for id in [reversal.id, correction.id, done.transferID, done.incomeID] {
      await #expect(throws: PayoutError.notEligible) { try await payouts.createPayout(request(id)) }
    }
    try await f.insert(Self.salary(103))
    var stale = try await request(F.id(103))
    stale.income.note = "older"
    await #expect(throws: PayoutError.changed) { try await payouts.createPayout(stale) }
    for account in [PayoutAccount.existing(Self.firma.id), .existing(F.card.id), .existing(F.id(999)), .new(name: " ")] {
      await #expect(throws: PayoutError.invalidAccount) { try await payouts.createPayout(request(F.id(103), account: account)) }
    }
    await #expect(throws: PayoutError.feeCategoryRequired) { try await payouts.createPayout(request(F.id(103), feeCategory: nil)) }
    await #expect(throws: PayoutError.invalidFee) { try await payouts.createPayout(request(F.id(103), fee: -1)) }
    #expect(try await stored(F.id(103)).txn == Self.salary(103))
  }

  // MARK: Link

  @Test("R-TX-8: both sides show the link and neither offers the button again")
  func link() async throws {
    let done = try await converted()
    let income = try await payouts.payoutInfo(for: done.incomeID)
    #expect(income.offer == nil && income.link?.role == .paidOutBy && income.link?.txnID == done.transferID)
    #expect(income.link?.accountName == "Firma USD" && income.link?.amountMinor == 5_000_00)
    let transfer = try await payouts.payoutInfo(for: done.transferID)
    #expect(transfer.offer == nil && transfer.link?.role == .payoutOf && transfer.link?.txnID == done.incomeID)
    #expect(transfer.link?.accountName == "Deel" && transfer.link?.amountMinor == 5_025_00)
  }

  @Test("R-TX-8: deleting the income clears the link; so does a transfer that becomes something else or leaves the platform")
  func repair() async throws {
    let first = try await converted()
    try await f.txns.delete(first.incomeID)
    #expect(try await stored(first.transferID).txn.payoutOfID == nil)
    #expect(try await stored(first.transferID).txn.type == .transfer)

    let second = try await converted(Self.salary(101))
    var row = try await stored(second.transferID)
    row.txn.note = "edited"
    try await f.txns.save(row.txn, lines: row.lines)
    #expect(try await stored(second.transferID).txn.payoutOfID == second.incomeID)
    row.txn.type = .expense
    row.txn.toAccountID = nil
    row.txn.toAmountMinor = nil
    try await f.txns.save(row.txn, lines: [])
    #expect(try await stored(second.transferID).txn.payoutOfID == nil)

    let third = try await converted(Self.salary(102))
    var income = try await stored(third.incomeID).txn
    income.accountID = Self.firma.id
    try await f.txns.save(income, lines: [])
    #expect(try await stored(third.transferID).txn.payoutOfID == nil)
  }

  @Test("R-TX-8: a raw delete that skips the repair leaves nothing to show, and the next write clears it")
  func dangling() async throws {
    let done = try await converted()
    try await f.database.write { try Txn.find(done.incomeID).delete().execute($0) }
    #expect(try await payouts.payoutInfo(for: done.transferID) == PayoutInfo())
    try await f.insert(F.expense(200, "2026-03-01", 1_00, F.food))
    #expect(try await stored(done.transferID).txn.payoutOfID == nil)
  }

  // MARK: Scheduled items

  @Test("R-TX-8, R-REC-7: a scheduled occurrence the income paid follows to the salary on the platform")
  func scheduled() async throws {
    let store = SQLiteScheduledStore(database: f.database, calendar: F.calendar)
    let item = ScheduledItem(
      type: .income, accountID: Self.firma.id, amountMinor: 5_000_00, categoryID: F.salary.id, payee: "ACME INC",
      startDay: "2026-03-05", createdAt: F.at("2026-01-01"))
    try await f.database.write { try ScheduledItem.insert { item }.execute($0) }
    try await f.insert(Self.salary())
    try await store.markPaid(itemID: item.id, expectedDay: Day("2026-03-05")!, txnID: F.id(100), kind: .linked)
    let done = try await payouts.createPayout(request(F.id(100), day: "2026-03-04"))
    let rows = try await store.occurrences(itemID: item.id)
    #expect(rows.count == 1 && rows.first?.txnID == done.incomeID && rows.first?.status == .paid)
    #expect(rows.first?.actualDay == "2026-03-04" && rows.first?.actualAmountMinor == 5_025_00)
  }

  // MARK: Undo of imports

  private func statement(_ txn: Txn, key: String = "pko:1") -> ImportCommit {
    let batch = ImportBatch(source: .pko, fileName: "a.csv", accountID: Self.firma.id)
    return ImportCommit(
      batch: batch, txns: [TxnWithLines(txn: txn, lines: [])], fingerprints: [ImportFingerprint(id: key, txnID: txn.id)])
  }

  @Test("R-TX-8, R-IMP-6: undoing the import that brought the salary removes the payout and the salary on the platform")
  func undoOwnBatch() async throws {
    let commit = statement(Self.salary())
    try await f.imports.commit(commit)
    let done = try await payouts.createPayout(request(F.id(100)))
    #expect(try await stored(F.id(100)).txn.importBatchID == commit.batch.id)
    #expect(try await f.imports.existingFingerprints(["pko:1"]) == ["pko:1": F.id(100)])
    try await f.imports.undo(commit.batch.id)
    #expect(try await f.txns.transaction(F.id(100)) == nil)
    #expect(try await f.txns.transaction(done.incomeID) == nil)
    #expect(try await balance(Self.deel) == 0)
    #expect(try await balance(Self.firma) == 100_00)
  }

  @Test("R-TX-8, R-CLR-7: undoing an import that only cleared the salary keeps the payout and drops the mark on the bank side")
  func undoClearing() async throws {
    var typed = Self.salary()
    typed.source = .manual
    typed.isCleared = false
    try await f.insert(typed)
    var linked = typed
    linked.isCleared = true
    let batch = ImportBatch(source: .pko, fileName: "a.csv", accountID: Self.firma.id)
    try await f.imports.commit(ImportCommit(batch: batch, updatedTxns: [linked], flagOriginals: [typed]))
    let done = try await payouts.createPayout(request(typed.id))
    #expect(try await stored(typed.id).txn.isToCleared)
    try await f.imports.undo(batch.id)
    let txn = try await stored(typed.id).txn
    #expect(txn.type == .transfer && !txn.isToCleared && !txn.isCleared && txn.payoutOfID == done.incomeID)
    #expect(try await balance(Self.deel) == 0)
  }

  @Test("R-TX-8, R-IMP-PKO-2: undoing an import that settled the salary's hold makes it that hold again, without a salary on the platform")
  func undoSettling() async throws {
    var hold = Self.salary()
    hold.isPendingAtBank = true
    hold.isCleared = false
    hold.amountMinor = 4_990_00
    try await f.insert(hold)
    let batch = ImportBatch(source: .pko, fileName: "a.csv", accountID: Self.firma.id)
    var settled = Self.salary()
    settled.isPendingAtBank = false
    try await f.imports.commit(ImportCommit(batch: batch, updatedTxns: [settled], flagOriginals: [hold]))
    let done = try await payouts.createPayout(request(hold.id))
    try await f.imports.undo(batch.id)
    let row = try await stored(hold.id)
    #expect(row.txn == hold && row.lines.isEmpty)
    #expect(try await f.txns.transaction(done.incomeID) == nil)
  }
}
