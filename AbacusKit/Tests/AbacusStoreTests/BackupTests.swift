import AbacusDomain
import AbacusStore
import Foundation
import SQLiteData
import Testing

@Suite("Backup")
struct BackupTests {
  typealias F = StoreFixture

  static func temporaryURL(_ name: String) -> URL {
    FileManager.default.temporaryDirectory
      .appending(path: "abacus-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
      .appending(path: name)
  }

  /// Row counts of every table, to compare databases.
  static func counts(_ database: any DatabaseWriter) throws -> [String: Int] {
    try database.read { db in
      let tables = try String.fetchAll(
        db, sql: "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%' AND name NOT LIKE 'grdb_%'")
      var counts: [String: Int] = [:]
      for table in tables {
        counts[table] = try Int.fetchOne(db, sql: "SELECT count(*) FROM \(table.quotedDatabaseIdentifier)")
      }
      return counts
    }
  }

  static func seedEverything(_ f: F) async throws {
    try f.seedBasics()
    let expense = F.expense(100, "2026-03-02", 10_00, F.groceries, event: F.trip)
    try await f.insert(expense, lines: [AttachedRecord(txnID: F.id(100), categoryID: F.fees.id, amountMinor: 1_00)])
    // A rule applied to it (v8 rule applications), then put back to Groceries by hand.
    var recategorised = expense
    recategorised.categoryID = F.eatingOut.id
    let rule = CategoryRule(pattern: "trip", categoryID: F.eatingOut.id)
    try await f.rules.apply(rule, records: RuleApplication.records(ruleID: rule.id, originals: [expense], changes: [recategorised]))
    try await f.txns.save(expense, lines: [AttachedRecord(txnID: F.id(100), categoryID: F.fees.id, amountMinor: 1_00)])
    try await f.imports.commit(ImportStoreTests.saldoCommit())
    let plan = BudgetPlan(effectiveMonth: "2026-01")
    try await f.budgets.save(
      plan, allocations: [BudgetAllocation(planID: plan.id, categoryID: F.food.id, limitMinor: 500_00, currency: .EUR)])
    try await f.rates.save([FXRate(day: "2026-03-02", base: .EUR, quote: .PLN, rateE8: 425_000_000, provider: "NBU")])
    try await f.rates.save(FXOverride(base: .EUR, quote: .PLN, rateE8: 430_000_000, fromDay: "2026-03-01"))
    try await f.settings.set(.displayCurrency, "PLN")
    // Debts (v13): a debt with a linked virtual account, a payment to it and a manual record.
    let debts = SQLiteDebtRepository(database: f.database, calendar: F.calendar)
    let debt = Debt(personName: "Person A")
    try await debts.save(debt)
    try await debts.save(DebtRecord(debtID: debt.id, kind: .forgaveThem, day: "2026-03-03", amountMinor: 20_00, currency: .PLN))
    try await f.insert(F.expense(101, "2026-03-03", 20_00, F.groceries))
    try await debts.transferToDebt(F.id(101), to: DebtLink(personName: "Person A", debtID: debt.id))
    try await f.accounts.saveGroup(AccountGroup(name: "Bank group"))
    // C38: an income an import turned into a transfer keeps its snapshot for undo.
    let income = F.income(102, "2026-03-04", 25_00, F.salary, account: F.card, payee: "In")
    try await f.insert(income)
    var transfer = income
    transfer.type = .transfer
    transfer.accountID = F.bank.id
    transfer.toAccountID = F.card.id
    transfer.toAmountMinor = 25_00
    transfer.categoryID = nil
    try await f.imports.commit(
      ImportCommit(batch: ImportBatch(source: .pko, fileName: "c38.csv"), updatedTxns: [transfer], absorbedOriginals: [income]))
    // N11 (v20): the payment to the debt connected with a partial payback.
    try await f.insert(F.income(103, "2026-03-05", 15_00, F.salary))
    let accountID = try await debts.transferToDebt(F.id(103), to: DebtLink(personName: "Person A", debtID: debt.id)).accountID
    let settlement = DebtSettlement(debtID: debt.id)
    try await debts.save(
      settlement,
      lines: [101, 103].map {
        DebtSettlementLine(settlementID: settlement.id, txnID: F.id($0), accountID: accountID, amountMinor: 15_00)
      })
    // N6 (v19): a finished reconciliation.
    try await f.database.write { db in
      try Reconciliation.insert {
        Reconciliation(accountID: F.bank.id, statementDay: "2026-04-01", closingMinor: 1_000_00, finishedAt: F.at("2026-04-02"))
      }.execute(db)
    }
    // N5 (v18): a scheduled item with a resolved occurrence, a forecast snapshot with an item, a dismissal.
    try await f.database.write { db in
      let item = ScheduledItem(type: .expense, accountID: F.bank.id, amountMinor: 49_00, payee: "Streamly", startDay: "2026-01-05")
      let snapshot = ForecastSnapshot(takenDay: "2026-04-02", startBalancesJSON: "{}", ratesJSON: "{}")
      try ScheduledItem.insert { item }.execute(db)
      try ScheduledOccurrence.insert {
        ScheduledOccurrence(itemID: item.id, expectedDay: "2026-03-05", expectedAmountMinor: 49_00, status: .skipped)
      }.execute(db)
      try ForecastSnapshot.insert { snapshot }.execute(db)
      try ForecastSnapshotItem.insert {
        ForecastSnapshotItem(snapshotID: snapshot.id, itemID: item.id, day: "2026-04-05", accountID: F.bank.id, amountMinor: -49_00)
      }.execute(db)
      try SuggestionDismissal.insert { SuggestionDismissal(accountID: F.bank.id, key: "gym|expense|PLN") }.execute(db)
    }
    // C48 (v17): the trace of a transaction moved to another account.
    try await f.database.write { db in
      try TxnMove.insert {
        TxnMove(txnID: F.id(100), fromAccountID: F.card.id, toAccountID: F.bank.id, movedAt: F.at("2026-04-01"))
      }.execute(db)
    }
  }

  @Test("R-SET-2: export writes all tables to one file; restore replaces all data with it")
  func roundTrip() async throws {
    let source = try F()
    try await Self.seedEverything(source)
    let url = Self.temporaryURL("backup.abacus")
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

    try await SQLiteBackup(database: source.database).export(to: url)
    #expect(FileManager.default.fileExists(atPath: url.path))
    // Exporting again overwrites the file.
    try await SQLiteBackup(database: source.database).export(to: url)

    let target = try F()
    try target.seedBasics()
    try await target.insert(F.expense(900, "2026-05-01", 99_00, F.transport))  // replaced by restore
    try await target.settings.set(.refundsReduceSpending, "true")
    try await SQLiteBackup(database: target.database).restore(from: url)

    let expected = try Self.counts(source.database)
    #expect(try Self.counts(target.database) == expected)
    #expect(expected.values.allSatisfy { $0 > 0 })
    #expect(try await target.txns.transaction(F.id(900)) == nil)
    #expect(try await target.txns.transaction(F.id(100))?.lines.count == 1)
    #expect(try await target.settings.displayCurrency() == .PLN)
    #expect(try await target.settings.refundsReduceSpending() == false)
    #expect(try await target.imports.existingFingerprints(["saldo:1"]).count == 1)
    #expect(try await target.budgets.plan(for: Month(year: 2026, month: 3))?.allocations.map(\.limit) == [
      Money(minorUnits: 500_00, currency: .EUR)
    ])
  }

  @Test("R-SET-2, D43: a backup from before per-limit currencies restores with each limit in its plan's currency")
  func restorePreCurrencyBackup() async throws {
    let url = Self.temporaryURL("v1.0.abacus")
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    try BudgetRepositoryTests.preCurrencyDatabase(at: url)
    let target = try F()
    try await SQLiteBackup(database: target.database).restore(from: url)
    #expect(try await target.budgets.plan(for: Month(year: 2026, month: 2))?.allocations.map(\.limit) == [
      Money(minorUnits: 400_00, currency: .EUR)
    ])
    #expect(try await target.budgets.plan(for: Month(year: 2026, month: 9))?.allocations.map(\.currency) == [.PLN, .PLN])
  }

  @Test("R-SET-2: a file that is not a backup is rejected and nothing changes")
  func invalidFile() async throws {
    let f = try F()
    try f.seedBasics()
    let url = Self.temporaryURL("not-a-backup.abacus")
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    try Data("hello".utf8).write(to: url)
    await #expect(throws: StoreError.invalidBackup) { try await SQLiteBackup(database: f.database).restore(from: url) }

    let empty = try DatabaseQueue(path: url.deletingLastPathComponent().appending(path: "empty.sqlite").path)
    try await empty.write { try $0.execute(sql: "CREATE TABLE t (x)") }
    try empty.close()
    await #expect(throws: StoreError.invalidBackup) {
      try await SQLiteBackup(database: f.database).restore(from: url.deletingLastPathComponent().appending(path: "empty.sqlite"))
    }
    #expect(try await f.accounts.accounts(includeArchived: true).count == 3)
  }

  @Test("R-SET-2: a backup from a newer app version is rejected")
  func newerVersion() async throws {
    let source = try F()
    try source.seedBasics()
    try await source.database.write { db in
      try db.execute(sql: "INSERT INTO grdb_migrations (identifier) VALUES ('v99: from the future')")
    }
    let url = Self.temporaryURL("future.abacus")
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    try await SQLiteBackup(database: source.database).export(to: url)

    let target = try F()
    await #expect(throws: StoreError.backupFromNewerVersion) { try await SQLiteBackup(database: target.database).restore(from: url) }
  }

  @Test("R-SET-2: restore works into an on-disk pool database")
  func restoreIntoPool() async throws {
    let source = try F()
    try await Self.seedEverything(source)
    let folder = Self.temporaryURL("pool")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let backupURL = folder.appending(path: "backup.abacus")
    try await SQLiteBackup(database: source.database).export(to: backupURL)

    let pool = try AbacusDatabase.open(at: folder.appending(path: "live.sqlite"))
    try await SQLiteBackup(database: pool).restore(from: backupURL)
    #expect(try Self.counts(pool) == Self.counts(source.database))
  }
}
