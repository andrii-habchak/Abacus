import AbacusDomain
import AbacusStore
import Foundation
import SQLiteData
import Testing

/// Connections in the store and their repair (R-DEBT-23, R-DEBT-27, N11a). Synthetic data only.
@Suite("Debt settlements store (N11a)")
struct DebtSettlementStoreTests {
  typealias F = StoreFixture

  /// Two loans (460 and 100 PLN) and a payback (100 EUR); the first loan and the payback connected.
  struct Env {
    let f: F
    let debt = Debt(personName: "Person A")
    let pln: Account
    let eur: Account
    let settlement: DebtSettlement
    var debts: SQLiteDebtRepository { SQLiteDebtRepository(database: f.database, calendar: F.calendar) }

    init(connected: Bool = true) async throws {
      f = try F()
      try f.seedBasics()
      let debts = SQLiteDebtRepository(database: f.database, calendar: F.calendar)
      try await debts.save(debt)
      pln = try await debts.createVirtualAccount(for: debt.id, currency: .PLN)
      eur = try await debts.createVirtualAccount(for: debt.id, currency: .EUR)
      settlement = DebtSettlement(id: F.id(700), debtID: debt.id)
      try await f.insert(F.transfer(300, "2026-02-01", from: F.bank, to: pln, 460_00))
      try await f.insert(F.transfer(301, "2026-02-02", from: F.bank, to: pln, 100_00))
      try await f.insert(F.transfer(302, "2026-03-10", from: eur, to: F.card, 100_00))
      if connected { try await debts.save(settlement, lines: [line(300, pln, 460_00), line(302, eur, 100_00)]) }
    }

    func line(_ n: Int, _ account: Account, _ amount: Int64) -> DebtSettlementLine {
      DebtSettlementLine(settlementID: settlement.id, txnID: F.id(n), accountID: account.id, amountMinor: amount)
    }

    /// Rows of both tables.
    func stored() async throws -> [Int] {
      try await f.database.read { db in [try DebtSettlement.fetchCount(db), try DebtSettlementLine.fetchCount(db)] }
    }

    func balances() async throws -> [Int64] {
      Calc.debtBalances(try await debts.book(), calendar: F.calendar)[debt.id]!.map(\.minorUnits)
    }
  }

  @Test("R-DEBT-23, R-DEBT-24, R-DEBT-27: save closes the debt balances only; disconnect reopens them")
  func saveAndDisconnect() async throws {
    let env = try await Env(connected: false)
    let accounts = try await env.f.accounts.balances(asOf: Day("2100-01-01")!)
    #expect(try await env.balances() == [-100_00, 560_00])
    try await env.debts.save(env.settlement, lines: [env.line(300, env.pln, 460_00), env.line(302, env.eur, 100_00)])
    #expect(try await env.balances() == [0, 100_00])
    #expect(try await env.f.accounts.balances(asOf: Day("2100-01-01")!) == accounts)
    let book = try await env.debts.book()
    #expect(book.settlements == [env.settlement] && book.settlementLines.count == 2)
    try await env.debts.deleteSettlement(env.settlement.id)
    #expect(try await env.stored() == [0, 0])
    #expect(try await env.balances() == [-100_00, 560_00])
    await #expect(throws: RepositoryError.notFound) { try await env.debts.deleteSettlement(env.settlement.id) }
  }

  @Test("R-DEBT-27, D77: disconnecting reopens a settled debt only when its balance is no longer zero")
  func disconnectReopens() async throws {
    func settled(_ env: Env, _ value: Bool) async throws {
      var debt = env.debt
      debt.isSettled = value
      try await env.debts.save(debt)
    }
    func isSettled(_ env: Env) async throws -> Bool { try #require(try await env.debts.book().debt(env.debt.id)).isSettled }

    // 460 PLN against 100 EUR: open again on both sides.
    let reopened = try await Env()
    try await settled(reopened, true)
    try await reopened.debts.deleteSettlement(reopened.settlement.id)
    #expect(try await isSettled(reopened) == false)

    // One currency on both sides: the balance is zero with and without the connection.
    let zero = try await Env(connected: false)
    try await zero.f.txns.delete(F.id(300))
    try await zero.f.txns.delete(F.id(302))
    try await zero.f.insert(F.transfer(303, "2026-03-11", from: zero.pln, to: F.bank, 100_00))
    try await zero.debts.save(zero.settlement, lines: [zero.line(301, zero.pln, 100_00), zero.line(303, zero.pln, 100_00)])
    try await settled(zero, true)
    try await zero.debts.deleteSettlement(zero.settlement.id)
    #expect(try await isSettled(zero))

    // An open debt is not written at all.
    let open = try await Env()
    let before = try await open.debts.book().debts
    try await open.debts.deleteSettlement(open.settlement.id)
    #expect(try await open.debts.book().debts == before)
  }

  @Test("R-DEBT-23: an edit replaces the lines and may use its own amounts; over-closing is refused and changes nothing")
  func editAndRefuse() async throws {
    let env = try await Env()
    try await env.debts.save(
      env.settlement, lines: [env.line(300, env.pln, 460_00), env.line(301, env.pln, 100_00), env.line(302, env.eur, 100_00)])
    #expect(try await env.stored() == [1, 3])
    #expect(try await env.balances() == [0, 0])
    let before = try await env.debts.book()
    let refused: [[DebtSettlementLine]] = [
      [], [env.line(300, env.pln, 460_00)], [env.line(300, env.pln, 460_01), env.line(302, env.eur, 100_00)],
      [env.line(300, env.eur, 1_00), env.line(302, env.eur, 1_00)], [env.line(399, env.pln, 1_00), env.line(302, env.eur, 1_00)],
    ]
    for lines in refused {
      await #expect(throws: DebtRepositoryError.invalidSettlement) { try await env.debts.save(env.settlement, lines: lines) }
    }
    // Another connection finds nothing left on the payback.
    await #expect(throws: DebtRepositoryError.invalidSettlement) {
      try await env.debts.save(
        DebtSettlement(debtID: env.debt.id), lines: [env.line(301, env.pln, 1_00), env.line(302, env.eur, 1)])
    }
    #expect(try await env.debts.book() == before)
  }

  @Test("R-DEBT-27: harmless edits keep the connection; deleting, shrinking or moving a transaction removes it as a whole")
  func repairOnTransactionWrites() async throws {
    let harmless = try await Env()
    var noted = F.transfer(300, "2026-02-01", from: F.bank, to: harmless.pln, 470_00)
    noted.note = "Edited"
    try await harmless.f.insert(noted)
    #expect(try await harmless.stored() == [1, 2])

    func removes(_ comment: Comment, _ work: (Env) async throws -> Void) async throws {
      let env = try await Env()
      try await work(env)
      #expect(try await env.stored() == [0, 0], comment)
    }
    try await removes("delete") { try await $0.f.txns.delete(F.id(302)) }
    try await removes("smaller amount") { try await $0.f.insert(F.transfer(300, "2026-02-01", from: F.bank, to: $0.pln, 459_99)) }
    try await removes("attached record") {
      try await $0.f.insert(
        F.transfer(302, "2026-03-10", from: $0.eur, to: F.card, 100_00),
        lines: [AttachedRecord(txnID: F.id(302), kind: .income, categoryID: F.cashback.id, amountMinor: 1_00)])
    }
    try await removes("transfer unlinked from the debt") { try await $0.debts.unlinkTransfer(F.id(300)) }
    try await removes("account unlinked") { try await $0.debts.unlink($0.eur.id) }
    try await removes("debt deleted") { try await $0.debts.delete($0.debt.id) }
    try await removes("rule save") {
      try await $0.f.rules.save(nil, updating: [F.transfer(300, "2026-02-01", from: F.bank, to: $0.pln, 1_00)])
    }
    try await removes("reconcile deletion") {
      try await SQLiteReconcileRepository(database: $0.f.database, calendar: F.calendar).finish(
        ReconcileFinish(
          accountID: F.card.id, statementDay: Day("2026-03-31")!, closingMinor: 0, deletions: [F.id(302)]))
    }
    try await removes("import changes the amount") {
      try await $0.f.imports.commit(
        ImportCommit(
          batch: ImportBatch(source: .pko, fileName: "a.csv"),
          updatedTxns: [F.transfer(300, "2026-02-01", from: F.bank, to: $0.pln, 450_00)]))
    }
  }

  @Test("R-DEBT-27: undoing an import with a connected transaction removes the connection; the others are open again")
  func importUndo() async throws {
    let env = try await Env(connected: false)
    try await env.f.txns.delete(F.id(302))
    let payback = F.transfer(303, "2026-03-10", from: env.eur, to: F.card, 100_00)
    let batch = ImportBatch(id: F.id(800), source: .pko, fileName: "b.csv")
    try await env.f.imports.commit(ImportCommit(batch: batch, txns: [TxnWithLines(txn: payback, lines: [])]))
    try await env.debts.save(env.settlement, lines: [env.line(300, env.pln, 460_00), env.line(303, env.eur, 100_00)])
    // A later import that touches nothing connected keeps it.
    try await env.f.imports.commit(ImportCommit(batch: ImportBatch(id: F.id(801), source: .pko, fileName: "c.csv")))
    try await env.f.imports.undo(F.id(801))
    #expect(try await env.stored() == [1, 2])
    try await env.f.imports.undo(batch.id)
    #expect(try await env.stored() == [0, 0])
    let movements = Calc.debtMovements(try await env.debts.book(), debtID: env.debt.id, calendar: F.calendar)
    #expect(movements.map(\.key.txnID) == [F.id(301), F.id(300)] && movements.allSatisfy { $0.status == .open })
  }

  @Test("R-DEBT-27: rolling back a debt rule takes the transfer off the person's account and removes the connection")
  func ruleRollback() async throws {
    let env = try await Env(connected: false)
    let expense = F.expense(310, "2026-02-03", 46_00, F.food)
    try await env.f.insert(expense)
    let rule = CategoryRule(pattern: "x", action: .debt, debtPersonName: "Person A")
    try await env.f.rules.apply(rule, records: RuleApplication.records(ruleID: rule.id, originals: [expense], changes: [expense]))
    let book = try await env.debts.book()
    let account = try #require(book.txns.first { $0.txn.id == F.id(310) }?.txn.toAccountID)
    #expect(account == env.pln.id)
    try await env.debts.save(env.settlement, lines: [env.line(310, env.pln, 46_00), env.line(302, env.eur, 10_00)])
    _ = try await env.f.rules.rollBack(rule.id)
    #expect(try await env.stored() == [0, 0])
  }

  @Test("R-DEBT-27: moving an imported batch off the person's external account removes the connection")
  func batchMove() async throws {
    let env = try await Env(connected: false)
    let external = Account(id: F.id(60), name: "Their bank", currency: .EUR, kind: .bank, openingDate: F.at("2026-01-01"))
    try await env.f.accounts.save(external)
    try await env.debts.link(external.id, to: env.debt.id, role: .external)
    let batch = ImportBatch(id: F.id(800), source: .pko, fileName: "d.csv", accountID: external.id)
    let paid = F.expense(320, "2026-03-10", 100_00, nil, account: external)
    try await env.f.imports.commit(ImportCommit(batch: batch, txns: [TxnWithLines(txn: paid, lines: [])]))
    try await env.debts.save(env.settlement, lines: [env.line(300, env.pln, 460_00), env.line(320, external, 100_00)])
    #expect(try await env.stored() == [1, 2])
    _ = try await env.f.imports.move(batch.id, txnIDs: [paid.id], to: F.card.id)
    #expect(try await env.stored() == [0, 0])
  }

  @Test("R-DEBT-27: of two connections on a payback that shrank, only the newer one goes")
  func shrunkPayback() async throws {
    let env = try await Env(connected: false)
    var older = env.settlement
    older.createdAt = F.at("2026-04-01")
    try await env.debts.save(older, lines: [env.line(300, env.pln, 276_00), env.line(302, env.eur, 60_00)])
    let newer = DebtSettlement(debtID: env.debt.id, createdAt: F.at("2026-04-02"))
    try await env.debts.save(newer, lines: [env.line(301, env.pln, 100_00), env.line(302, env.eur, 21_74)])
    try await env.f.insert(F.transfer(302, "2026-03-10", from: env.eur, to: F.card, 70_00))
    #expect(try await env.debts.book().settlements.map(\.id) == [older.id])
  }
}
