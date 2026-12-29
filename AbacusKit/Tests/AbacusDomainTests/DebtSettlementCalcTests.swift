import AbacusDomain
import Foundation
import Testing

/// Connected loans and paybacks (R-DEBT-23…27, N11a). Synthetic data only.
@Suite("Debt settlement calculators (N11a)")
struct DebtSettlementCalcTests {
  static let calendar = Fx.calendar
  static let rates = FakeConverter(
    [
      ("2026-01-01", .EUR, .PLN, "4.00"), ("2026-03-10", .EUR, .PLN, "4.60"), ("2026-03-20", .EUR, .PLN, "5.00"),
      ("2026-01-01", .PLN, .UAH, "10.00"), ("2026-01-01", .EUR, .UAH, "46.00"),
    ], latest: [(.EUR, .PLN, "4.60"), (.PLN, .UAH, "10.00"), (.EUR, .UAH, "46.00")])

  /// A person with a PLN, a EUR and a UAH account; `move` books a transfer between mine and theirs.
  struct Book {
    var debt = Debt(id: Fx.id(900), personName: "Person A")
    let mine = Fx.account(1, .PLN, opening: 10_000_00)
    let accounts: [Currency: Account] = [
      .PLN: Fx.account(2, .PLN, .debt), .EUR: Fx.account(3, .EUR), .UAH: Fx.account(4, .UAH, .debt),
    ]
    var txns: [TxnWithLines] = []
    var settlements: [DebtSettlement] = []
    var lines: [DebtSettlementLine] = []

    /// Positive = into the person's account.
    @discardableResult
    mutating func move(_ n: Int, _ day: String, _ amount: Int64, _ currency: Currency) -> DebtMovementKey {
      let theirs = accounts[currency]!
      txns.append(
        amount > 0
          ? Fx.transfer(amount, from: mine, to: theirs, received: amount, on: day, id: Fx.id(n))
          : Fx.transfer(-amount, from: theirs, to: mine, received: -amount, on: day, id: Fx.id(n)))
      return DebtMovementKey(txnID: Fx.id(n), accountID: theirs.id)
    }

    mutating func connect(_ n: Int, _ closes: [(DebtMovementKey, Int64)]) {
      let item = DebtSettlement(id: Fx.id(n), debtID: debt.id, createdAt: Date(timeIntervalSince1970: Double(n)))
      settlements.append(item)
      lines += closes.map { Self.line(item.id, $0.0, $0.1) }
    }

    mutating func connect(_ n: Int, _ proposal: DebtConnectionProposal) {
      settlements.append(DebtSettlement(id: Fx.id(n), debtID: debt.id, createdAt: Date(timeIntervalSince1970: Double(n))))
      lines += proposal.lines(settlementID: Fx.id(n))
    }

    static func line(_ settlement: UUID, _ key: DebtMovementKey, _ amount: Int64) -> DebtSettlementLine {
      DebtSettlementLine(settlementID: settlement, txnID: key.txnID, accountID: key.accountID, amountMinor: amount)
    }

    var value: DebtBook {
      DebtBook(
        debts: [debt],
        links: accounts.values.map { DebtAccountLink(accountID: $0.id, debtID: debt.id, role: .virtual) },
        accounts: accounts.values.sorted { $0.id.uuidString < $1.id.uuidString }, txns: txns, settlements: settlements,
        settlementLines: lines)
    }

    func balance(_ currency: Currency, through day: String? = nil) -> Int64 {
      Calc.debtBalance(
        value, debtID: debt.id, currency: currency, through: day.flatMap(Day.init), calendar: DebtSettlementCalcTests.calendar
      ).minorUnits
    }

    func movement(_ key: DebtMovementKey) -> DebtMovement {
      movements.first { $0.key == key }!
    }

    var movements: [DebtMovement] {
      Calc.debtMovements(value, debtID: debt.id, calendar: DebtSettlementCalcTests.calendar)
    }

    func propose(
      _ keys: [DebtMovementKey], _ mode: DebtConnectionMode, converter: FakeConverter = DebtSettlementCalcTests.rates,
      currency: Currency? = nil
    ) -> DebtConnectionProposal {
      Calc.debtConnectionProposal(
        movements: movements, selected: Set(keys), mode: mode, currency: currency, converter: converter)
    }
  }

  /// Three PLN loans, one EUR payback worth 1,978.00 PLN on its day.
  static func threeToOne() -> (book: Book, loans: [DebtMovementKey], payback: DebtMovementKey) {
    var b = Book()
    let loans = [b.move(10, "2026-02-01", 1_000_00, .PLN), b.move(11, "2026-02-05", 800_00, .PLN), b.move(12, "2026-02-10", 200_00, .PLN)]
    let payback = b.move(13, "2026-03-10", -430_00, .EUR)
    return (b, loans, payback)
  }

  @Test("R-DEBT-23, R-DEBT-24, R-DEBT-25: three PLN loans and one EUR payback, fully paid back, end at zero in both currencies")
  func threeLoansOnePayback() {
    var (b, loans, payback) = Self.threeToOne()
    #expect(b.balance(.PLN) == 2_000_00 && b.balance(.EUR) == -430_00)
    let proposal = b.propose(loans + [payback], .fullyPaidBack)
    #expect(proposal.perspective == .iLent && proposal.rateDay == Day("2026-03-10"))
    #expect(proposal.loanTotals == [Money(minorUnits: 2_000_00, currency: .PLN)])
    #expect(proposal.paybackTotals == [Money(minorUnits: 430_00, currency: .EUR)])
    #expect(proposal.paybackValue == Money(minorUnits: 1_978_00, currency: .PLN))
    #expect(proposal.difference == Money(minorUnits: 22_00, currency: .PLN) && !proposal.isEven)
    #expect(proposal.issue == nil && proposal.allowedModes == DebtConnectionMode.allCases)
    let inEUR = b.propose(loans + [payback], .fullyPaidBack, currency: .EUR)
    #expect(inEUR.difference == Money(minorUnits: 4_78, currency: .EUR), "22 / 4.6")
    b.connect(500, proposal)
    #expect(b.balance(.PLN) == 0 && b.balance(.EUR) == 0)
    #expect((loans + [payback]).allSatisfy { b.movement($0).status == .paidBack })
    #expect(b.movement(payback).settlementIDs == [Fx.id(500)])
  }

  @Test("R-DEBT-25: keep the rest open closes the smaller side fully and the larger one up to its value, oldest first")
  func keepRestOpen() {
    var (b, loans, payback) = Self.threeToOne()
    let proposal = b.propose(loans + [payback], .keepRestOpen)
    #expect(proposal.loans.map(\.closesMinor) == [1_000_00, 800_00, 178_00])
    #expect(proposal.paybacks.map(\.closesMinor) == [430_00])
    #expect(proposal.loans.last?.restMinor == 22_00)
    b.connect(500, proposal)
    #expect(b.balance(.PLN) == 22_00 && b.balance(.EUR) == 0)
    #expect(loans.map { b.movement($0).status } == [.paidBack, .paidBack, .partlyPaidBack])
    #expect(b.movement(loans[2]).openMinor == 22_00)
    // The rest can be connected to the next payback.
    let last = b.move(14, "2026-03-15", -22_00, .PLN)
    let rest = b.propose([loans[2], last], .keepRestOpen)
    #expect(rest.isEven)
    b.connect(501, rest)
    #expect(b.balance(.PLN) == 0 && b.movement(loans[2]).status == .paidBack)
    #expect(b.movement(loans[2]).settlementIDs == [Fx.id(500), Fx.id(501)])
  }

  @Test("R-DEBT-25: a payback worth more than the loans keeps its own rest open")
  func overpaid() {
    var b = Book()
    let loan = b.move(10, "2026-02-01", 460_00, .PLN)
    let first = b.move(11, "2026-03-09", -60_00, .EUR)
    let second = b.move(12, "2026-03-10", -70_00, .EUR)
    let proposal = b.propose([loan, first, second], .keepRestOpen)
    #expect(proposal.difference == Money(minorUnits: -138_00, currency: .PLN))
    #expect(proposal.paybacks.map(\.closesMinor) == [60_00, 40_00])
    b.connect(500, proposal)
    #expect(b.balance(.PLN) == 0 && b.balance(.EUR) == -30_00)
  }

  @Test("R-DEBT-23: several paybacks for one loan, one payback across two connections, three loans with two paybacks")
  func manyToMany() {
    var b = Book()
    let loan = b.move(10, "2026-02-01", 920_00, .PLN)
    let p1 = b.move(11, "2026-03-10", -100_00, .EUR)
    let p2 = b.move(12, "2026-03-11", -100_00, .EUR)
    let even = b.propose([loan, p1, p2], .keepRestOpen)
    #expect(even.isEven)
    b.connect(500, even)
    #expect(b.balance(.PLN) == 0 && b.balance(.EUR) == 0)

    var c = Book()
    let l1 = c.move(10, "2026-02-01", 100_00, .PLN)
    let l2 = c.move(11, "2026-02-02", 200_00, .PLN)
    let shared = c.move(12, "2026-03-10", -300_00, .PLN)
    c.connect(500, [(l1, 100_00), (shared, 100_00)])
    #expect(c.movement(shared).status == .partlyPaidBack && c.movement(shared).openMinor == 200_00)
    c.connect(501, [(l2, 200_00), (shared, 200_00)])
    #expect(c.movement(shared).status == .paidBack && c.movement(shared).settlementIDs == [Fx.id(500), Fx.id(501)])
    #expect(c.balance(.PLN) == 0)

    var d = Book()
    let keys = [
      d.move(10, "2026-02-01", 460_00, .PLN), d.move(11, "2026-02-02", 100_00, .EUR), d.move(12, "2026-02-03", 4_600_00, .UAH),
      d.move(13, "2026-03-09", -920_00, .PLN), d.move(14, "2026-03-10", -100_00, .EUR),
    ]
    let mixed = d.propose(keys, .keepRestOpen)
    #expect(mixed.loanValue == Money(minorUnits: 1_380_00, currency: .PLN) && mixed.isEven)
    d.connect(500, mixed)
    #expect([Currency.PLN, .EUR, .UAH].allSatisfy { d.balance($0) == 0 })
  }

  @Test("R-DEBT-25: UAH, EUR and PLN loans against a smaller PLN payback close oldest first across currencies")
  func mixedCurrencies() {
    var b = Book()
    let uah = b.move(10, "2026-02-01", 1_000_00, .UAH)  // 100 PLN
    let eur = b.move(11, "2026-02-02", 100_00, .EUR)  // 460 PLN
    let pln = b.move(12, "2026-02-03", 50_00, .PLN)
    let back = b.move(13, "2026-03-10", -330_00, .PLN)
    let proposal = b.propose([uah, eur, pln, back], .keepRestOpen, currency: .PLN)
    #expect(proposal.loans.map(\.closesMinor) == [1_000_00, 50_00, 0])
    #expect(proposal.difference == Money(minorUnits: 280_00, currency: .PLN))
    #expect(proposal.lines(settlementID: Fx.id(500)).count == 3, "a loan that closes nothing gets no line")
    b.connect(500, proposal)
    #expect(b.balance(.UAH) == 0 && b.balance(.EUR) == 50_00)
    // PLN: 50 lent, 330 paid back and closed.
    #expect(b.balance(.PLN) == 50_00)
    #expect(b.movement(pln).status == .open)
  }

  @Test("R-DEBT-23: when I borrowed, money from their account is the loan and mine the payback")
  func borrowed() {
    var b = Book()
    let loan = b.move(10, "2026-02-01", -100_00, .EUR)
    let back = b.move(11, "2026-03-10", 400_00, .PLN)
    let proposal = b.propose([loan, back], .keepRestOpen)
    #expect(proposal.perspective == .iBorrowed && proposal.loans.map(\.id) == [loan] && proposal.paybacks.map(\.id) == [back])
    #expect(proposal.loanValue == Money(minorUnits: 100_00, currency: .EUR))
    #expect(proposal.loans[0].closesMinor == 86_96, "400 / 4.6")
    b.connect(500, proposal)
    #expect(b.balance(.PLN) == 0 && b.balance(.EUR) == -13_04)
    #expect(b.movement(loan).status == .partlyPaidBack && b.movement(back).status == .paidBack)
  }

  @Test("R-DEBT-24: an even same-currency connection needs no rate and leaves the balance as it is")
  func sameCurrency() {
    var b = Book()
    let loan = b.move(10, "2026-02-01", 100_00, .PLN)
    let back = b.move(11, "2026-02-05", -60_00, .PLN)
    let keep = b.propose([loan, back], .keepRestOpen, converter: FakeConverter())
    #expect(keep.missingRates.isEmpty && keep.difference == Money(minorUnits: 40_00, currency: .PLN))
    b.connect(500, keep)
    #expect(b.balance(.PLN) == 40_00 && b.movement(loan).openMinor == 40_00)
    // Fully paid back drops the 40.
    b.settlements = []
    b.lines = []
    b.connect(501, b.propose([loan, back], .fullyPaidBack, converter: FakeConverter()))
    #expect(b.balance(.PLN) == 0)
  }

  @Test("R-DEBT-25: without a rate only Fully paid back is possible and the gap is reported")
  func missingRate() {
    let (b, loans, payback) = Self.threeToOne()
    let keep = b.propose(loans + [payback], .keepRestOpen, converter: FakeConverter())
    #expect(keep.issue == .missingRate && keep.lines(settlementID: UUID()).isEmpty)
    #expect(keep.allowedModes == [.fullyPaidBack])
    #expect(keep.missingRates == [MissingRate(from: .EUR, to: .PLN, day: Day("2026-03-10"))])
    #expect(keep.difference == nil && keep.loanValue == nil && !keep.isEven)
    let full = b.propose(loans + [payback], .fullyPaidBack, converter: FakeConverter())
    #expect(full.issue == nil && full.lines(settlementID: UUID()).count == 4)
  }

  @Test("R-DEBT-23: a proposal needs a loan and a payback in two transactions")
  func proposalIssues() {
    var (b, loans, payback) = Self.threeToOne()
    #expect(b.propose(loans, .fullyPaidBack).issue == .noPayback)
    #expect(b.propose([], .fullyPaidBack).issue == .noLoan)
    let own = Fx.transfer(100_00, from: b.accounts[.PLN]!, to: b.accounts[.EUR]!, received: 23_00, on: "2026-03-01", id: Fx.id(20))
    b.txns.append(own)
    let sides = [Currency.PLN, .EUR].map { DebtMovementKey(txnID: Fx.id(20), accountID: b.accounts[$0]!.id) }
    #expect(b.propose(sides, .fullyPaidBack).issue == .singleTransaction)
    b.connect(500, [(sides[0], 100_00), (sides[1], 23_00)])
    #expect(Calc.brokenDebtSettlements(b.value) == [Fx.id(500)])
    // Its status needs both sides.
    b.settlements = []
    b.lines = []
    b.connect(501, [(sides[1], 23_00), (payback, 23_00)])
    #expect(Calc.debtPaybackStatuses(b.movements)[Fx.id(20)] == .partlyPaidBack)
  }

  @Test("R-DEBT-25: rounding never over-closes, leaves no stray cent and always closes one side fully")
  func rounding() {
    // 2,000.00 PLN at 4.60 is 434.7826 EUR: both neighbouring cent amounts pay it in full.
    for cents in [434_78, 434_79] as [Int64] {
      var b = Book()
      let loan = b.move(10, "2026-02-01", 2_000_00, .PLN)
      let back = b.move(11, "2026-03-10", -cents, .EUR)
      let proposal = b.propose([loan, back], .keepRestOpen)
      #expect(proposal.isEven && proposal.loans[0].restMinor == 0 && proposal.paybacks[0].restMinor == 0)
    }
    var state: UInt64 = 7
    func random(_ below: UInt64) -> Int64 {
      state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
      return Int64((state >> 33) % below) + 1
    }
    for _ in 0..<400 {
      var b = Book()
      var keys: [DebtMovementKey] = []
      for n in 0..<6 {
        let currency = [Currency.PLN, .EUR, .UAH][Int(random(3)) - 1]
        keys.append(b.move(10 + n, "2026-02-0\(n + 1)", (n < 3 ? 1 : -1) * random(n == 0 ? 50 : 90_000), currency))
      }
      let proposal = b.propose(keys, .keepRestOpen)
      let items = proposal.loans + proposal.paybacks
      #expect(items.allSatisfy { $0.closesMinor >= 0 && $0.restMinor >= 0 })
      #expect(proposal.loans.allSatisfy { $0.restMinor == 0 } || proposal.paybacks.allSatisfy { $0.restMinor == 0 })
      let before = accountBalances(b)
      b.connect(500, proposal)
      #expect(Calc.brokenDebtSettlements(b.value).isEmpty)
      #expect(accountBalances(b) == before, "R-DEBT-24: account balances never change")
      // The balance is what stays open, currency by currency.
      for currency in [Currency.PLN, .EUR, .UAH] {
        let open = b.movements.filter { $0.currency == currency }
          .reduce(Int64(0)) { $0 + ($1.direction == .toThem ? $1.openMinor : -$1.openMinor) }
        #expect(b.balance(currency) == open)
      }
    }
  }

  private func accountBalances(_ b: Book) -> [DebtAccountBalance] {
    Calc.debtAccountBalances(b.value, debtID: b.debt.id, calendar: Self.calendar)
  }

  @Test("R-DEBT-27: a connection that no longer holds is ignored as a whole")
  func broken() {
    func check(_ comment: Comment, _ change: (inout DebtBook, DebtMovementKey, DebtMovementKey) -> Void) {
      var b = Book()
      let loan = b.move(10, "2026-02-01", 460_00, .PLN)
      let back = b.move(11, "2026-03-10", -100_00, .EUR)
      b.connect(500, [(loan, 460_00), (back, 100_00)])
      #expect(Calc.brokenDebtSettlements(b.value).isEmpty)
      var book = b.value
      change(&book, loan, back)
      #expect(Calc.brokenDebtSettlements(book) == [Fx.id(500)], comment)
      #expect(Calc.debtClosings(book, calendar: Self.calendar).isEmpty, comment)
      #expect(Calc.debtMovements(book, debtID: b.debt.id, calendar: Self.calendar).allSatisfy { $0.status == .open }, comment)
    }
    check("missing transaction") { book, _, back in book.txns.removeAll { $0.txn.id == back.txnID } }
    check("amount below the closed one") { book, loan, _ in
      let i = book.txns.firstIndex { $0.txn.id == loan.txnID }!
      book.txns[i].txn.amountMinor = 459_99
      book.txns[i].txn.toAmountMinor = 459_99
    }
    check("another account") { book, loan, _ in
      book.txns[book.txns.firstIndex { $0.txn.id == loan.txnID }!].txn.toAccountID = Fx.id(4)
    }
    check("account unlinked") { book, _, back in book.links.removeAll { $0.accountID == back.accountID } }
    check("account of another debt") { book, _, back in
      book.links[book.links.firstIndex { $0.accountID == back.accountID }!].debtID = UUID()
    }
    check("direction turned") { book, _, back in
      let i = book.txns.firstIndex { $0.txn.id == back.txnID }!
      book.txns[i] = Fx.income(100_00, book.accounts.first { $0.id == back.accountID }!, on: "2026-03-10", id: back.txnID)
    }
    check("zero amount") { book, _, _ in book.settlementLines[0].amountMinor = 0 }
    check("no lines") { book, _, _ in book.settlementLines = [] }
  }

  @Test("R-DEBT-23: of two connections closing more than the transaction, the newer one loses, whatever the input order")
  func overClosed() {
    var b = Book()
    let l1 = b.move(10, "2026-02-01", 100_00, .PLN)
    let l2 = b.move(11, "2026-02-02", 100_00, .PLN)
    let back = b.move(12, "2026-03-10", -150_00, .PLN)
    b.connect(501, [(l2, 100_00), (back, 100_00)])
    b.connect(500, [(l1, 100_00), (back, 100_00)])
    #expect(Calc.brokenDebtSettlements(b.value) == [Fx.id(501)])
    #expect(b.movement(l1).status == .paidBack && b.movement(l2).status == .open)
    // The same check when saving: the new one must fit what the stored ones leave.
    b.settlements = [b.settlements[1]]
    b.lines = b.lines.filter { $0.settlementID == Fx.id(500) }
    func canSave(_ id: Int, _ amount: Int64) -> Bool {
      let item = DebtSettlement(id: Fx.id(id), debtID: b.debt.id, createdAt: Date(timeIntervalSince1970: 1))
      return Calc.canSaveDebtSettlement(
        item, lines: [Book.line(item.id, l2, amount), Book.line(item.id, back, amount)], in: b.value)
    }
    #expect(canSave(502, 50_00) && !canSave(502, 50_01))
    #expect(canSave(500, 100_00), "an edit does not compete with its own stored amounts")
  }

  @Test("R-DEBT-26: totals are the actual effect on the person's account, attached records included")
  func attachedRecords() {
    var b = Book()
    let theirs = b.accounts[.PLN]!
    b.txns.append(Fx.transfer(100_00, from: theirs, to: b.mine, on: "2026-03-10", lines: [Fx.line(5_00)], id: Fx.id(30)))
    let movement = b.movements[0]
    #expect(movement.totalMinor == 105_00 && movement.direction == .fromThem && movement.status == .open)
  }

  @Test("R-DEBT-24: the closing counts from the day of the connection's latest transaction")
  func throughDay() {
    var (b, loans, payback) = Self.threeToOne()
    b.connect(500, b.propose(loans + [payback], .fullyPaidBack))
    #expect(b.balance(.PLN, through: "2026-03-09") == 2_000_00 && b.balance(.EUR, through: "2026-03-09") == 0)
    #expect(b.balance(.PLN, through: "2026-03-10") == 0 && b.balance(.EUR, through: "2026-03-10") == 0)
  }

  @Test("R-DEBT-7, R-DEBT-24: net worth drops the closed amounts with the flag on, from that day; with it off nothing changes")
  func netWorth() {
    for counts in [true, false] {
      var (b, loans, payback) = Self.threeToOne()
      b.debt.countsInNetWorth = counts
      func worth(_ day: String) -> Int64 {
        Calc.netWorth(
          accounts: [b.mine] + b.value.accounts, txns: b.txns, currency: .PLN, converter: Self.rates, through: Day(day),
          debts: b.value, calendar: Self.calendar
        ).total.minorUnits
      }
      func series() -> [Int64] {
        Calc.netWorthSeries(
          accounts: [b.mine] + b.value.accounts, txns: b.txns, currency: .PLN, converter: Self.rates,
          today: Day("2026-04-05")!, monthEnds: 2, debts: b.value, calendar: Self.calendar
        ).points.map(\.value.minorUnits)
      }
      let before = (worth("2026-03-09"), worth("2026-03-10"))
      let february = series()[0]
      b.connect(500, b.propose(loans + [payback], .fullyPaidBack))
      #expect(worth("2026-03-09") == before.0)
      // 2,000 PLN − 430 EUR at 4.60 = 22 PLN were still counted before.
      #expect(worth("2026-03-10") == before.1 - (counts ? 22_00 : 0))
      #expect(series()[0] == february && series()[2] == worth("2026-04-05"))
      #expect(
        Calc.debtSummary(b.value, currency: .PLN, converter: Self.rates, calendar: Self.calendar).people.isEmpty,
        "R-DEBT-6: nothing open for the widget")
    }
  }

  @Test("R-DEBT-23: the suggestion picks the loans that together come closest to the payback, none after it")
  func suggestion() {
    var b = Book()
    let a = b.move(10, "2026-02-01", 1_000_00, .PLN)
    let c = b.move(11, "2026-02-05", 800_00, .PLN)
    b.move(12, "2026-02-10", 500_00, .PLN)
    let e = b.move(13, "2026-02-11", 200_00, .PLN)
    let back = b.move(14, "2026-03-10", -430_00, .EUR)
    b.move(15, "2026-03-11", 1_978_00, .PLN)
    func suggest(_ converter: FakeConverter) -> Set<DebtMovementKey> {
      Calc.suggestedDebtLoans(for: [back], movements: b.movements, converter: converter)
    }
    #expect(suggest(Self.rates) == [a, c, e])
    #expect(suggest(FakeConverter()).isEmpty, "no rate, no suggestion")
    #expect(Calc.suggestedDebtLoans(for: [a, back], movements: b.movements, converter: Self.rates).isEmpty)
    #expect(b.movements.map(\.key.txnID).first == Fx.id(15), "candidates are newest first")
  }
}
