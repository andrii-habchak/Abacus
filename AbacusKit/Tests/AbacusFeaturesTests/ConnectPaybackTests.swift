import AbacusDomain
import AbacusFX
import AbacusStore
import Foundation
import SQLiteData
import Testing

@testable import AbacusFeatures

/// The connect payback window, the connections on the Debts tab, the list badges and the editor
/// line (R-DEBT-23…27, D77, N11b). Synthetic data only.
@MainActor
@Suite("Connect payback (N11b)")
struct ConnectPaybackTests {
  /// 1000, 800 and 200 PLN lent to one person, 430 EUR paid back on 2026-09-10 at 4.30.
  struct Env {
    let database: any DatabaseWriter
    let tab: DebtsModel
    let debt: Debt
    let pln: Account
    let eur: Account
    var txns: SQLiteTxnRepository { SQLiteTxnRepository(database: database) }

    @MainActor
    init(rate: String = "4.30", openingPLN: Int64 = 0) async throws {
      let database = try DebtSample.database()
      self.database = database
      let debts = SQLiteDebtRepository(database: database)
      let debt = Debt(personName: "Robin Sample")
      self.debt = debt
      try await debts.save(debt)
      pln = try await debts.createVirtualAccount(for: debt.id, currency: .PLN, name: nil, openingBalanceMinor: openingPLN)
      eur = try await debts.createVirtualAccount(for: debt.id, currency: .EUR)
      let table = RateTable(
        rates: [],
        overrides: [
          FXOverride(base: .EUR, quote: .PLN, rateE8: RateScale.scaled(Decimal(string: rate)!), fromDay: "2026-09-01")
        ], today: PreviewData.today)
      tab = DebtsModel(
        dependencies: DebtsDependencies(
          debts: debts, accounts: SQLiteAccountRepository(database: database), converter: { table },
          today: { PreviewData.today }, format: DebtConnectionModelTests.format))
      for (n, amount) in [1_000_00, 800_00, 200_00].enumerated() {
        try await add(n + 1, "2026-09-0\(n + 1)", from: PreviewData.pkoPersonal, to: pln, Int64(amount), "Loan \(n + 1)")
      }
      try await add(9, "2026-09-10", from: eur, to: PreviewData.revolutEUR, 430_00, "Payback")
      await tab.load()
      tab.selectedPerson = debt.personKey
    }

    func add(_ n: Int, _ day: String, from: Account, to: Account, _ amount: Int64, _ payee: String) async throws {
      try await txns.save(
        Txn(
          id: id(n), type: .transfer, occurredAt: PreviewData.at(day), accountID: from.id, amountMinor: amount,
          toAccountID: to.id, payee: payee), lines: [])
    }

    func id(_ n: Int) -> Txn.ID { PreviewData.id(7000 + n) }

    @MainActor func draft(_ numbers: Int..., editing: DebtSettlement.ID? = nil) async -> DebtConnectionModel {
      let draft = tab.connectionModel(debtID: debt.id, editing: editing)
      await draft.load()
      for number in numbers { draft.toggle(DebtMovementKey(txnID: id(number), accountID: number > 8 ? eur.id : pln.id)) }
      return draft
    }

    /// The balances the draft announces, as the stored ones look.
    @MainActor func announced(_ draft: DebtConnectionModel) -> [Money]? {
      switch draft.outcome {
      case .settledUp: []
      case .open(let balances): balances.map(\.money)
      default: nil
      }
    }

    @MainActor func balances() -> [Money] { tab.book.balances(of: debt.id).filter { $0.minorUnits != 0 } }
  }

  @Test("R-DEBT-25, R-DEBT-26: the window compares, asks, and shows the statuses and the debt the choice leads to")
  func window() async throws {
    let env = try await Env()
    let draft = await env.draft()
    #expect(draft.personName == "Robin Sample" && draft.outcome == .incomplete && !draft.canSwitchPerspective)
    #expect(draft.hint == "Tick what you lent and what came back." && !draft.canSuggestLoans)
    draft.toggle(draft.paybacks[0].id)
    #expect(draft.canSuggestLoans && draft.comparison?.text == "430.00 EUR back")
    // 1,800 PLN is closer to 1,849 PLN than all three loans.
    draft.suggestLoans()
    #expect(draft.loans.map(\.isSelected) == [false, true, true] && draft.comparison?.verdictText == "49.00 PLN over")
    draft.toggle(draft.loans[0].id)
    #expect(draft.comparison?.text == "2,000.00 PLN lent · 430.00 EUR back = 1,849.00 PLN at 4.30")
    #expect(draft.comparison?.verdictText == "151.00 PLN short")

    // Nothing is preset; what both answers agree on is shown already.
    #expect(draft.mode == nil && draft.needsChoice && !draft.canSave && draft.outcome == .undecided)
    #expect(draft.hint == "Choose what happens to the difference.")
    #expect(draft.loans.map(\.status) == [.open, .paidBack, .paidBack] && draft.paybacks[0].status == .paidBack)
    #expect(draft.detail(of: .fullyPaidBack) == "Everything ticked closes, the 151.00 PLN difference is dropped")
    #expect(draft.detail(of: .keepRestOpen) == "151.00 PLN stays open")

    draft.mode = .keepRestOpen
    #expect(draft.loans.map(\.status) == [.partlyPaidBack, .paidBack, .paidBack] && draft.canSave && draft.hint == nil)
    #expect(draft.outcome == .open([.init(money: Money(minorUnits: 151_00, currency: .PLN), text: "−151.00 PLN", label: "you lent")]))
    draft.mode = .fullyPaidBack
    #expect(draft.loans.allSatisfy { $0.status == .paidBack } && draft.outcome == .settledUp)
    // A row that is not ticked keeps its status, and another selection asks again.
    draft.toggle(draft.loans[0].id)
    #expect(draft.loans[0].status == .open && draft.mode == nil)
  }

  @Test("R-DEBT-25: even sides ask nothing")
  func even() async throws {
    let env = try await Env()
    try await env.add(8, "2026-09-12", from: env.pln, to: PreviewData.pkoPersonal, 200_00, "Back")
    await env.tab.load()
    let draft = await env.draft(3, 8)
    #expect(draft.comparison?.text == "200.00 PLN lent · 200.00 PLN back" && draft.comparison?.verdictText == "Even")
    #expect(draft.offeredModes.isEmpty && draft.mode == nil && draft.canSave && draft.hint == nil)
    #expect(draft.loans[0].status == .paidBack)
  }

  @Test("R-DEBT-24: the announced debt is the stored one: opening balance, manual record and other transactions count")
  func outcomeMatchesTheBook() async throws {
    let env = try await Env(openingPLN: 70_00)
    try await env.tab.dependencies.debts.save(
      DebtRecord(debtID: env.debt.id, kind: .forgaveThem, day: "2026-09-11", amountMinor: 5_00, currency: .EUR))
    await env.tab.load()
    for mode in DebtConnectionMode.allCases {
      // Loan 3 stays out. 1,800 PLN against 430 EUR = 1,849 PLN: more came back than was lent.
      let draft = await env.draft(1, 2, 9)
      #expect(draft.comparison?.verdictText == "49.00 PLN over")
      draft.mode = mode
      let announced = env.announced(draft)
      #expect(await draft.save())
      #expect(announced == env.balances() && announced?.isEmpty == false)

      // Editing leaves its own amounts out of the start.
      let stored = try #require(env.tab.book.settlements.first)
      let edit = await env.draft(3, editing: stored.id)
      #expect(edit.comparison?.verdictText == "151.00 PLN short")
      edit.mode = mode
      let edited = env.announced(edit)
      #expect(await edit.save())
      #expect(edited == env.balances())
      await env.tab.disconnect(stored.id)
    }
  }

  @Test("R-DEBT-23: when I borrowed the columns, words and signs turn round; the switch shows only when both readings hold")
  func borrowed() async throws {
    let env = try await Env()
    // Borrowed 50 EUR and returned it, next to the open loans.
    try await env.add(10, "2026-09-12", from: env.eur, to: PreviewData.revolutEUR, 50_00, "Borrowed")
    try await env.add(11, "2026-09-20", from: PreviewData.revolutEUR, to: env.eur, 40_00, "Returned")
    await env.tab.load()
    let draft = await env.draft(10, 11)
    #expect(draft.perspective == .iLent && draft.canSwitchPerspective)
    draft.switchPerspective()
    #expect(draft.perspective.loansTitle == "You borrowed" && draft.perspective.paybacksTitle == "You paid back")
    #expect(draft.loans.filter(\.isSelected).map(\.title) == ["Borrowed"])
    #expect(draft.comparison?.text == "50.00 EUR borrowed · 40.00 EUR paid back")
    #expect(draft.comparison?.verdictText == "10.00 EUR short")
    draft.mode = .keepRestOpen
    let announced = env.announced(draft)
    #expect(await draft.save())
    #expect(announced == env.balances())
  }

  @Test("R-DEBT-25: the payback day's rate is fetched once; it reopens the question only for Keep the rest open")
  func fetchesRates() async throws {
    let env = try await Env()
    actor Source {
      var days: [Day] = []
      func ask(_ days: [Day]) { self.days += days }
      var table: RateTable {
        let known = days.isEmpty ? [] : [
          FXOverride(base: .EUR, quote: .PLN, rateE8: RateScale.scaled(Decimal(string: "4.30")!), fromDay: "2026-09-01")
        ]
        return RateTable(rates: [], overrides: known, today: PreviewData.today)
      }
    }
    let source = Source()
    var dependencies = env.tab.dependencies
    dependencies.converter = { await source.table }
    dependencies.requestRates = { await source.ask($0) }
    let draft = DebtConnectionModel(dependencies: dependencies, debtID: env.debt.id)
    await draft.load()
    draft.toggle(draft.loans[0].id)
    #expect(draft.ratesTask == nil)
    draft.toggle(draft.paybacks[0].id)
    #expect(draft.isFetchingRates && draft.missingRateText == "Getting the rates of Sep 10, 2026…")
    #expect(draft.offeredModes == [.fullyPaidBack])
    draft.mode = .fullyPaidBack
    await draft.ratesTask?.value
    #expect(!draft.isFetchingRates && draft.missingRateText == nil && draft.mode == .fullyPaidBack)
    #expect(draft.comparison?.verdictText == "1,649.00 PLN over" && draft.offeredModes.count == 2)
    draft.toggle(draft.loans[1].id)
    await draft.ratesTask?.value
    #expect(await source.days == [Day("2026-09-10")!])
  }

  @Test("R-DEBT-23, D77: the card lists the connection; Disconnect says what opens again and reopens a settled debt")
  func card() async throws {
    let env = try await Env()
    #expect(env.tab.canConnect(env.debt.id) && env.tab.selectedConnections.isEmpty)
    env.tab.beginConnect(env.debt.id)
    let draft = try #require(env.tab.connection)
    await draft.load()
    for row in draft.loans + draft.paybacks { draft.toggle(row.id) }
    draft.mode = .fullyPaidBack
    draft.note = "Autumn"
    #expect(await draft.save())
    #expect(env.tab.connection == nil && !env.tab.canConnect(env.debt.id))

    let row = try #require(env.tab.selectedConnections.first)
    #expect(row.loansTitle == "You lent" && row.paybacksTitle == "Paid back" && row.note == "Autumn")
    #expect(row.loans.map(\.title) == ["Loan 1", "Loan 2", "Loan 3"])
    #expect(row.loans[0].detail == "Sep 1, 2026 · Robin Sample (PLN)" && row.loans[0].amountText == "1,000.00 PLN")
    #expect(row.paybacks.map(\.amountText) == ["430.00 EUR"] && row.paybacks[0].totalText == nil)
    let message = "2,000.00 PLN lent and 430.00 EUR paid back open again. The transactions stay."
    #expect(env.tab.disconnectMessage(row.id) == message)

    // Not settled by itself; "Mark settled" is available as for any zero balance.
    #expect(env.tab.selectedHeader?.isSettled == false && env.tab.selectedHeader?.canSettle == true)
    await env.tab.setSettled(env.debt.id, true)
    env.tab.filter = .settled
    env.tab.selectedPerson = env.debt.personKey
    #expect(env.tab.disconnectMessage(row.id) == message + " Robin Sample's debt is marked settled; it opens again too.")
    env.tab.beginConnect(env.debt.id, editing: row.id)
    #expect(env.tab.connection == nil)
    await env.tab.disconnect(row.id)
    #expect(env.tab.filter == .active && env.tab.selectedHeader?.name == "Robin Sample")
    #expect(env.tab.selectedHeader?.isSettled == false && env.tab.selectedConnections.isEmpty)
  }

  // MARK: Transactions list

  private func list(_ env: Env, pageSize: Int = 500) -> TransactionsViewModel {
    let model = TransactionsViewModel(
      transactions: env.txns, accounts: SQLiteAccountRepository(database: env.database),
      categories: SQLiteCategoryRepository(database: env.database), events: SQLiteEventRepository(database: env.database),
      converter: RateTable.transactionsPreview, displayCurrency: .PLN,
      filters: TransactionFilters(dateRange: TransactionFilters.allDates), today: { PreviewData.today },
      debts: SQLiteDebtRepository(database: env.database), pageSize: pageSize)
    model.makeConnection = { env.tab.connectionModel(debtID: $0, editing: $1, preselecting: $2) }
    return model
  }

  private func badges(_ model: TransactionsViewModel) -> [String: [String]] {
    let rows = model.content.days.flatMap(\.rows)
    return Dictionary(rows.map { ($0.title, $0.badges.map(\.label)) }, uniquingKeysWith: { first, _ in first })
  }

  @Test("R-DEBT-26: the list badges paid back rows, Open only under a debt filter; every page gets its badges")
  func listBadges() async throws {
    let env = try await Env()
    let draft = await env.draft(1, 2, 3, 9)
    draft.mode = .keepRestOpen
    #expect(await draft.save())
    try await env.add(4, "2026-09-15", from: PreviewData.pkoPersonal, to: env.pln, 60_00, "Loan 4")
    for pageSize in [500, 3] {
      let model = list(env, pageSize: pageSize)
      await model.load()
      while model.hasMoreRows { await model.loadMore() }
      let shown = badges(model)
      #expect(shown["Loan 1"] == ["Paid back"] && shown["Payback"] == ["Paid back"])
      #expect(shown["Loan 3"] == ["Partly paid back"] && shown["Loan 4"] == [])
    }
    let model = list(env)
    await model.load()
    await model.loadDebtOptions()
    model.toggleDebt(env.debt.id)
    await model.reload()
    #expect(badges(model)["Loan 4"] == ["Open"] && badges(model)["Loan 1"] == ["Paid back"])
  }

  @Test("R-DEBT-23: Connect Payback… ticks the transaction; a closed one opens its connection; others are not offered")
  func listAction() async throws {
    let env = try await Env()
    let model = list(env)
    await model.load()
    let other = try #require(model.rows.first { $0.txn.type == .expense }).txn.id
    #expect(model.connectTitle(other) == nil)
    #expect(model.connectTitle(env.id(9)) == "Connect Payback…")
    model.beginConnect(env.id(9))
    let draft = try #require(model.connection)
    await draft.load()
    #expect(draft.paybacks.filter(\.isSelected).map(\.title) == ["Payback"] && draft.loans.allSatisfy { !$0.isSelected })
    for row in draft.loans { draft.toggle(row.id) }
    draft.mode = .fullyPaidBack
    #expect(await draft.save())
    #expect(model.connection == nil)

    await model.reload()
    #expect(model.connectTitle(env.id(1)) == "Edit Connection…")
    model.beginConnect(env.id(1))
    #expect(model.connection?.editing == env.tab.book.settlements.first?.id)
    // A settled debt is reopened first.
    await env.tab.setSettled(env.debt.id, true)
    await model.reload()
    #expect(model.connectTitle(env.id(1)) == nil)
  }

  // MARK: Editor

  private func editor(_ env: Env, _ id: Txn.ID) async -> TransactionEditorModel {
    var dependencies = TransactionEditorDependencies(
      transactions: env.txns, accounts: SQLiteAccountRepository(database: env.database),
      categories: SQLiteCategoryRepository(database: env.database), events: SQLiteEventRepository(database: env.database),
      rules: SQLiteRuleRepository(database: env.database), settings: SQLiteSettingsRepository(database: env.database),
      converter: RateTable.transactionsPreview)
    dependencies.debts = SQLiteDebtRepository(database: env.database)
    dependencies.makeConnection = { env.tab.connectionModel(debtID: $0, editing: $1, preselecting: $2) }
    let model = TransactionEditorModel(mode: .edit(id), dependencies: dependencies)
    await model.load()
    return model
  }

  @Test("R-DEBT-23: the editor names the other side and opens it when there is one")
  func editorLine() async throws {
    let env = try await Env()
    #expect(await editor(env, env.id(1)).connectionLink == nil)
    let draft = await env.draft(1, 2, 3, 9)
    draft.mode = .keepRestOpen
    #expect(await draft.save())
    #expect(await editor(env, env.id(3)).connectionLink?.text.hasPrefix("Partly paid back by Payback · 430.00 EUR · ") == true)

    let payback = await editor(env, env.id(9))
    let text = try #require(payback.connectionLink?.text)
    #expect(text.hasPrefix("Pays back Loan 1 · 1,000.00 PLN · ") && text.hasSuffix("2026, and 2 more"))
    #expect(payback.connectionLink?.openID == nil)

    let loan = await editor(env, env.id(1))
    #expect(loan.connectionLink?.text.hasPrefix("Paid back by Payback · 430.00 EUR · ") == true)
    #expect(loan.connectionLink?.openID == env.id(9))
    await loan.openConnectionLink()
    #expect(loan.mode == .edit(env.id(9)) && loan.connectionLink?.text == text)
    loan.duplicate()
    #expect(loan.connectionLink == nil && loan.connectTitle == nil)
  }

  @Test("R-DEBT-23: the editor's button opens the window with the transaction ticked and shows the result at once")
  func editorButton() async throws {
    let env = try await Env()
    let other = try #require(PreviewData.txns.first { $0.type == .expense })
    #expect(await editor(env, other.id).connectTitle == nil)

    let model = await editor(env, env.id(9))
    #expect(model.connectTitle == "Connect Payback…")
    // Unsaved edits are saved first.
    let note = model.note
    model.note = "Changed"
    model.beginConnect()
    #expect(model.connection == nil && model.payoutHint != nil)
    model.note = note

    model.beginConnect()
    let draft = try #require(model.connection)
    await draft.load()
    #expect(draft.paybacks.filter(\.isSelected).map(\.title) == ["Payback"])
    for row in draft.loans { draft.toggle(row.id) }
    draft.mode = .fullyPaidBack
    #expect(await draft.save())
    #expect(model.connection == nil)
    for _ in 0..<200 where model.connectionLink == nil { try await Task.sleep(for: .milliseconds(10)) }
    #expect(model.connectionLink?.text.hasPrefix("Pays back Loan 1") == true)
    #expect(model.connectTitle == "Edit Connection…")
    model.beginConnect()
    #expect(model.connection?.editing == env.tab.book.settlements.first?.id)
    model.cancelConnect()

    await env.tab.setSettled(env.debt.id, true)
    #expect(await editor(env, env.id(9)).connectTitle == nil)
  }
}
