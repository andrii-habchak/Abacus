import AbacusDomain
import AbacusFX
import AbacusStore
import Foundation
import SQLiteData
import Testing

@testable import AbacusFeatures

/// The draft of a connection (R-DEBT-23…27, N11a) on the sample debts.
@MainActor
@Suite("Debt connection draft (N11a)")
struct DebtConnectionModelTests {
  static let day = Day("2026-09-10")!
  static let format = ManageFormat(locale: Locale(identifier: "en_US"), calendar: .current)

  /// A new debt: 1000, 800 and 200 PLN lent, 430 EUR paid back at `rate`.
  static func tab(rate: String? = "4.60") async throws -> (tab: DebtsModel, debt: Debt) {
    let database = try DebtSample.database()
    let debts = SQLiteDebtRepository(database: database)
    let debt = Debt(personName: "Robin Sample")
    try await debts.save(debt)
    let pln = try await debts.createVirtualAccount(for: debt.id, currency: .PLN)
    let eur = try await debts.createVirtualAccount(for: debt.id, currency: .EUR)
    let txns = SQLiteTxnRepository(database: database)
    for (n, amount) in [1_000_00, 800_00, 200_00].enumerated() {
      try await txns.save(
        Txn(
          type: .transfer, occurredAt: PreviewData.at("2026-09-0\(n + 1)"), accountID: PreviewData.pkoPersonal.id,
          amountMinor: Int64(amount), toAccountID: pln.id, payee: "Loan \(n + 1)"), lines: [])
    }
    try await txns.save(
      Txn(
        type: .transfer, occurredAt: PreviewData.at("2026-09-10"), accountID: eur.id, amountMinor: 430_00,
        toAccountID: PreviewData.revolutEUR.id, payee: "Payback"), lines: [])
    let overrides = rate.map {
      [FXOverride(base: .EUR, quote: .PLN, rateE8: RateScale.scaled(Decimal(string: $0)!), fromDay: "2026-09-10")]
    }
    let table = RateTable(rates: [], overrides: overrides ?? [], today: PreviewData.today)
    let model = DebtsModel(
      dependencies: DebtsDependencies(
        debts: debts, accounts: SQLiteAccountRepository(database: database), converter: { table },
        today: { PreviewData.today }, format: format))
    await model.load()
    return (model, debt)
  }

  @Test("R-DEBT-5, R-DEBT-23, R-DEBT-25: pick, decide the difference, save: both currencies close and the debt can be settled")
  func connectAndSettle() async throws {
    let (tab, debt) = try await Self.tab()
    #expect(!tab.canSettle(debt.id))
    let draft = tab.connectionModel(debtID: debt.id)
    await draft.load()
    #expect(draft.perspective == .iLent)
    #expect(draft.loans.map(\.title) == ["Loan 3", "Loan 2", "Loan 1"] && draft.paybacks.map(\.title) == ["Payback"])
    #expect(draft.comparison == nil && !draft.canSave)
    draft.toggle(draft.paybacks[0].id)
    draft.suggestLoans()
    #expect(draft.loans.allSatisfy { $0.isSelected })
    #expect(draft.comparison?.text == "2,000.00 PLN lent · 430.00 EUR back = 1,978.00 PLN at 4.60")
    #expect(draft.comparison?.verdictText == "22.00 PLN short" && draft.comparison?.verdict == .short)
    // The user decides each time; a new selection asks again.
    #expect(draft.offeredModes == [.fullyPaidBack, .keepRestOpen] && !draft.canSave)
    draft.mode = .keepRestOpen
    #expect(draft.canSave && draft.loans[0].restText == "22.00 PLN stays open")
    draft.toggle(draft.loans[0].id)
    #expect(draft.mode == nil && !draft.canSave)
    draft.toggle(draft.loans[0].id)
    draft.mode = .fullyPaidBack
    var notified = 0
    tab.onDataChange = { notified += 1 }
    #expect(await draft.save())
    #expect(notified == 1 && tab.canSettle(debt.id))
    #expect(tab.paybackStatuses(of: debt.id).values.map(\.title) == Array(repeating: "Paid back", count: 4))

    // Editing starts from the stored selection; disconnecting reopens everything.
    let stored = try #require(tab.book.settlements.first)
    let edit = tab.connectionModel(debtID: debt.id, editing: stored.id)
    await edit.load()
    #expect(edit.loans.filter(\.isSelected).count == 3 && edit.mode == nil)
    #expect(await edit.disconnect())
    #expect(!tab.canSettle(debt.id) && tab.book.settlements.isEmpty)
    #expect(Set(tab.paybackStatuses(of: debt.id).values) == [.open])
  }

  @Test("R-DEBT-25: without a rate only Fully paid back is offered and the text says why")
  func missingRate() async throws {
    let (tab, debt) = try await Self.tab(rate: nil)
    let draft = tab.connectionModel(debtID: debt.id)
    await draft.load()
    for row in draft.loans + draft.paybacks { draft.toggle(row.id) }
    #expect(draft.offeredModes == [.fullyPaidBack] && !draft.canSave)
    #expect(draft.missingRateText == "No rate for EUR → PLN on Sep 10, 2026, so the two sides can't be compared.")
    #expect(draft.comparison?.text == "2,000.00 PLN lent · 430.00 EUR back" && draft.comparison?.verdict == nil)
    draft.mode = .fullyPaidBack
    #expect(draft.canSave)
  }

  @Test("R-DEBT-27: a draft whose transactions were connected meanwhile is refused and reloaded")
  func stale() async throws {
    let (tab, debt) = try await Self.tab()
    let first = tab.connectionModel(debtID: debt.id)
    let second = tab.connectionModel(debtID: debt.id)
    for draft in [first, second] {
      await draft.load()
      for row in draft.loans + draft.paybacks { draft.toggle(row.id) }
      draft.mode = .fullyPaidBack
    }
    #expect(await first.save())
    #expect(await second.save() == false)
    #expect(second.errorMessage != nil && second.selected.isEmpty && second.movements.isEmpty && !second.canSave)
  }

  @Test("R-REC-13, R-DEBT-24: forecast and snapshot debt terms leave closed amounts out like net worth does")
  func forecastTerms() async throws {
    let (tab, debt) = try await Self.tab()
    var counted = debt
    counted.countsInNetWorth = true
    try await tab.dependencies.debts.save(counted)
    let draft = tab.connectionModel(debtID: debt.id)
    await draft.load()
    for row in draft.loans + draft.paybacks { draft.toggle(row.id) }
    draft.mode = .keepRestOpen
    #expect(await draft.save())
    var book = tab.book
    book.debts = book.debts.filter { $0.id == debt.id }
    let calendar = Calendar.current
    func terms(_ day: Day) -> [Currency: Int64] {
      ForecastDebtTerms.terms(
        book: book,
        accountBalances: Calc.balances(accounts: book.accounts, txns: book.txns, through: day, calendar: calendar)
          .mapValues(\.minorUnits),
        currencies: Dictionary(uniqueKeysWithValues: book.accounts.map { ($0.id, $0.currency) }), day: day,
        closings: Calc.debtClosings(book, calendar: calendar))
    }
    #expect(terms(Self.day) == [.PLN: 22_00])
    #expect(terms(Day("2026-09-09")!) == [.PLN: 2_000_00])
    for day in [Self.day, Day("2026-09-09")!] {
      let balances = Calc.debtBalances(book, through: day, calendar: calendar)[debt.id]!.filter { $0.minorUnits != 0 }
      #expect(terms(day) == Dictionary(uniqueKeysWithValues: balances.map { ($0.currency, $0.minorUnits) }))
    }
  }
}
