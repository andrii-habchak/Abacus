import Foundation

// Connected loans and paybacks (R-DEBT-23…27, docs/status/N11a.md): what each connection closes,
// which connections are broken, the open amount and status of every transaction of a debt, and the
// proposal for a new connection.

// MARK: - Movements

/// One transaction on one linked account of a debt: what a connection line points at.
public struct DebtMovementKey: Hashable, Sendable {
  public let txnID: Txn.ID
  public let accountID: Account.ID

  public init(txnID: Txn.ID, accountID: Account.ID) {
    self.txnID = txnID
    self.accountID = accountID
  }
}

/// The direction on the person's account. Which of the two is the loan depends on who lent
/// (`DebtPerspective`).
public enum DebtMovementDirection: Hashable, Sendable {
  /// Money into the person's account: I lent or I repaid (they owe me more).
  case toThem
  /// Money out of the person's account: they repaid or I borrowed (they owe me less).
  case fromThem

  public var opposite: DebtMovementDirection { self == .toThem ? .fromThem : .toThem }
}

/// Whose loans a connection returns.
public enum DebtPerspective: CaseIterable, Hashable, Sendable {
  case iLent
  case iBorrowed

  public var loanDirection: DebtMovementDirection { self == .iLent ? .toThem : .fromThem }
}

/// R-DEBT-26: derived, never stored; separate from a debt marked settled.
public enum DebtPaybackStatus: Hashable, Sendable {
  case open, partlyPaidBack, paidBack

  init(closed: Int64, open: Int64) {
    self = closed == 0 ? .open : open == 0 ? .paidBack : .partlyPaidBack
  }
}

/// A transaction's effect on one linked account and how much of it connections close.
public struct DebtMovement: Hashable, Sendable, Identifiable {
  public let key: DebtMovementKey
  public let debtID: Debt.ID
  public let currency: Currency
  public let occurredAt: Date
  public let day: Day
  public let direction: DebtMovementDirection
  /// The actual effect on the account, attached records included; positive.
  public let totalMinor: Int64
  /// Closed by valid connections.
  public let closedMinor: Int64
  /// The connections it is in, oldest first.
  public let settlementIDs: [DebtSettlement.ID]

  public var id: DebtMovementKey { key }
  public var openMinor: Int64 { totalMinor - closedMinor }
  public var status: DebtPaybackStatus { DebtPaybackStatus(closed: closedMinor, open: openMinor) }

  static func isOlder(_ a: DebtMovement, _ b: DebtMovement) -> Bool {
    (a.occurredAt, a.key.txnID.uuidString, a.key.accountID.uuidString)
      < (b.occurredAt, b.key.txnID.uuidString, b.key.accountID.uuidString)
  }
}

/// One closed amount as the debt balance sees it (R-DEBT-24).
public struct DebtClosing: Hashable, Sendable {
  public let settlementID: DebtSettlement.ID
  public let debtID: Debt.ID
  public let accountID: Account.ID
  public let currency: Currency
  /// The day of the connection's latest transaction: the closing counts from then on.
  public let day: Day
  /// What it adds to the debt's balance in `currency`: minus the signed closed amount.
  public let adjustmentMinor: Int64

  /// Whether it counts in a balance through `day` (nil = now, everything counts).
  public func counts(through day: Day?) -> Bool { day.map { self.day <= $0 } ?? true }
}

// MARK: - Validity (R-DEBT-27)

private struct DebtSettlementLedger {
  struct Entry {
    let settlement: DebtSettlement
    let lines: [DebtSettlementLine]
  }

  var valid: [Entry] = []
  var broken: Set<DebtSettlement.ID> = []
  var closed: [DebtMovementKey: Int64] = [:]
  /// Signed effect of the transactions named by lines, per linked account.
  var effects: [DebtMovementKey: Int64] = [:]

  /// Connections are taken oldest first (`createdAt`, then id) and each claims its amounts; one that
  /// does not fit what the earlier ones left is broken. `last` is taken after all others.
  init(_ book: DebtBook, excluding excluded: DebtSettlement.ID? = nil, last: DebtSettlement.ID? = nil) {
    guard !book.settlements.isEmpty else { return }
    let debtOf = Dictionary(book.links.map { ($0.accountID, $0.debtID) }, uniquingKeysWith: { first, _ in first })
    let known = Set(book.accounts.map(\.id))
    let named = Set(book.settlementLines.map(\.txnID))
    for item in book.txns where named.contains(item.txn.id) {
      for effect in Calc.effects(of: item) where effect.amountMinor != 0 {
        effects[DebtMovementKey(txnID: item.txn.id, accountID: effect.accountID)] = effect.amountMinor
      }
    }
    let linesOf = Dictionary(grouping: book.settlementLines, by: \.settlementID)
    let ordered = book.settlements.filter { $0.id != excluded }.sorted {
      ($0.id == last ? 1 : 0, $0.createdAt, $0.id.uuidString) < ($1.id == last ? 1 : 0, $1.createdAt, $1.id.uuidString)
    }
    for settlement in ordered {
      let lines = linesOf[settlement.id] ?? []
      if let claimed = claim(lines, debtID: settlement.debtID, debtOf: debtOf, accounts: known) {
        closed = claimed
        valid.append(Entry(settlement: settlement, lines: lines))
      } else {
        broken.insert(settlement.id)
      }
    }
  }

  /// `closed` with these lines added, or nil when one of them does not hold.
  private func claim(
    _ lines: [DebtSettlementLine], debtID: Debt.ID, debtOf: [Account.ID: Debt.ID], accounts: Set<Account.ID>
  ) -> [DebtMovementKey: Int64]? {
    var closed = self.closed
    var toThem = false
    var fromThem = false
    for line in lines {
      let key = DebtMovementKey(txnID: line.txnID, accountID: line.accountID)
      guard line.amountMinor > 0, accounts.contains(line.accountID), debtOf[line.accountID] == debtID,
        let effect = effects[key]
      else { return nil }
      let before = closed[key] ?? 0
      guard line.amountMinor <= abs(effect) - before else { return nil }
      closed[key] = before + line.amountMinor
      if effect > 0 { toThem = true } else { fromThem = true }
    }
    // A loan and a payback, which are two transactions: one transfer between two of the person's
    // accounts touches both directions but returns nothing.
    guard toThem, fromThem, Set(lines.map(\.txnID)).count > 1 else { return nil }
    return closed
  }
}

extension Calc {
  /// Connections that no longer hold: ignored by every calculator and deleted by the store.
  public static func brokenDebtSettlements(_ book: DebtBook) -> Set<DebtSettlement.ID> {
    DebtSettlementLedger(book).broken
  }

  /// Whether this connection can be stored: valid next to the other valid ones. A stored version of
  /// it is left out, so an edit may use its own amounts again.
  public static func canSaveDebtSettlement(
    _ settlement: DebtSettlement, lines: [DebtSettlementLine], in book: DebtBook
  ) -> Bool {
    var book = book
    book.settlements.removeAll { $0.id == settlement.id }
    book.settlementLines.removeAll { $0.settlementID == settlement.id }
    book.settlements.append(settlement)
    book.settlementLines += lines
    return !DebtSettlementLedger(book, last: settlement.id).broken.contains(settlement.id)
  }

  /// What the valid connections take out of the debts' balances (R-DEBT-24).
  public static func debtClosings(_ book: DebtBook, calendar: Calendar = .current) -> [DebtClosing] {
    guard !book.settlements.isEmpty else { return [] }
    let ledger = DebtSettlementLedger(book)
    let currencies = Dictionary(book.accounts.map { ($0.id, $0.currency) }, uniquingKeysWith: { first, _ in first })
    let dates = Dictionary(book.txns.map { ($0.txn.id, $0.txn.occurredAt) }, uniquingKeysWith: { first, _ in first })
    return ledger.valid.flatMap { entry -> [DebtClosing] in
      guard let latest = entry.lines.compactMap({ dates[$0.txnID] }).max() else { return [] }
      let day = Day(latest, calendar: calendar)
      return entry.lines.compactMap { line in
        let key = DebtMovementKey(txnID: line.txnID, accountID: line.accountID)
        guard let effect = ledger.effects[key], let currency = currencies[line.accountID] else { return nil }
        return DebtClosing(
          settlementID: entry.settlement.id, debtID: entry.settlement.debtID, accountID: line.accountID,
          currency: currency, day: day, adjustmentMinor: effect > 0 ? -line.amountMinor : line.amountMinor)
      }
    }
  }

  /// Every transaction of the debt per linked account with its total, closed and open amount
  /// (R-DEBT-26), newest first. With `excluding`, as if that connection did not exist (editing it).
  /// The candidates of the picker are those with `openMinor > 0`.
  public static func debtMovements(
    _ book: DebtBook, debtID: Debt.ID, excluding settlementID: DebtSettlement.ID? = nil,
    calendar: Calendar = .current
  ) -> [DebtMovement] {
    let ledger = DebtSettlementLedger(book, excluding: settlementID)
    var settlements: [DebtMovementKey: [DebtSettlement.ID]] = [:]
    for entry in ledger.valid {
      for key in Set(entry.lines.map({ DebtMovementKey(txnID: $0.txnID, accountID: $0.accountID) })) {
        settlements[key, default: []].append(entry.settlement.id)
      }
    }
    let currencies = Dictionary(book.accounts(of: debtID).map { ($0.id, $0.currency) }, uniquingKeysWith: { first, _ in first })
    var movements: [DebtMovement] = []
    for item in book.txns {
      for effect in effects(of: item) where effect.amountMinor != 0 {
        guard let currency = currencies[effect.accountID] else { continue }
        let key = DebtMovementKey(txnID: item.txn.id, accountID: effect.accountID)
        movements.append(
          DebtMovement(
            key: key, debtID: debtID, currency: currency, occurredAt: item.txn.occurredAt,
            day: Day(item.txn.occurredAt, calendar: calendar), direction: effect.amountMinor > 0 ? .toThem : .fromThem,
            totalMinor: abs(effect.amountMinor), closedMinor: ledger.closed[key] ?? 0,
            settlementIDs: settlements[key] ?? []))
      }
    }
    return movements.sorted { DebtMovement.isOlder($1, $0) }
  }

  /// One status per transaction (R-DEBT-26). A transfer between two accounts of the person has two
  /// movements: it is paid back or open only when both are.
  public static func debtPaybackStatuses(_ movements: [DebtMovement]) -> [Txn.ID: DebtPaybackStatus] {
    Dictionary(movements.map { ($0.key.txnID, $0.status) }, uniquingKeysWith: { $0 == $1 ? $0 : .partlyPaidBack })
  }

  /// Who lent, judged from the oldest of these movements: the first money given is the loan. Nil
  /// without movements.
  public static func debtPerspective(_ movements: some Sequence<DebtMovement>) -> DebtPerspective? {
    movements.min(by: DebtMovement.isOlder).map { $0.direction == .toThem ? .iLent : .iBorrowed }
  }
}

// MARK: - Proposal (R-DEBT-25)

public enum DebtConnectionMode: CaseIterable, Hashable, Sendable {
  /// Every selected open amount closes; a difference disappears.
  case fullyPaidBack
  /// The smaller side closes fully, the larger one up to the same value, oldest first.
  case keepRestOpen
}

public enum DebtConnectionIssue: Hashable, Sendable {
  /// No loan (or no payback) with an open amount is selected.
  case noLoan, noPayback
  /// Both sides are one transfer between the person's own accounts.
  case singleTransaction
  /// "Keep the rest open" needs a rate that is not known.
  case missingRate
}

/// What connecting the selected transactions would store and how the two sides compare.
public struct DebtConnectionProposal: Hashable, Sendable {
  /// A selected transaction and how much of its open amount closes (0 = left out).
  public struct Item: Hashable, Sendable, Identifiable {
    public let movement: DebtMovement
    public let closesMinor: Int64

    public var id: DebtMovementKey { movement.key }
    /// Open after the connection is saved.
    public var restMinor: Int64 { movement.openMinor - closesMinor }
  }

  public let mode: DebtConnectionMode
  public let perspective: DebtPerspective
  /// Oldest first.
  public let loans: [Item]
  public let paybacks: [Item]
  /// Open amounts selected on each side, per currency in display order.
  public let loanTotals: [Money]
  public let paybackTotals: [Money]
  /// The day of the latest selected payback, whose rate compares the sides.
  public let rateDay: Day?
  /// Each side's open amounts in one currency; nil when a rate is missing or a side is empty.
  public let loanValue: Money?
  public let paybackValue: Money?
  /// Loans minus paybacks (positive = less was paid back than lent), rounded once; zero when the
  /// sides are even.
  public let difference: Money?
  public let missingRates: Set<MissingRate>
  public let issue: DebtConnectionIssue?

  /// Nothing to ask: both modes close everything.
  public var isEven: Bool { difference?.minorUnits == 0 }
  public var allowedModes: [DebtConnectionMode] {
    missingRates.isEmpty ? [.fullyPaidBack, .keepRestOpen] : [.fullyPaidBack]
  }

  /// The lines to save, empty while there is an `issue`.
  public func lines(settlementID: DebtSettlement.ID) -> [DebtSettlementLine] {
    guard issue == nil else { return [] }
    return (loans + paybacks).filter { $0.closesMinor > 0 }.map {
      DebtSettlementLine(
        settlementID: settlementID, txnID: $0.movement.key.txnID, accountID: $0.movement.key.accountID,
        amountMinor: $0.closesMinor)
    }
  }
}

extension Calc {
  /// R-DEBT-25: the connection of the `selected` movements (those with an open amount).
  ///
  /// `movements` come from `debtMovements` (with `excluding` while editing). `perspective` nil =
  /// judged from the selection; `currency` nil = that of the oldest loan.
  ///
  /// Rounding. Values are compared as unrounded decimals. Sides count as even when they differ by
  /// less than the smallest step they can be paid in: one minor unit of the finest currency of
  /// either side, or of the comparison currency, whichever is worth most. (2000.00 PLN can only be
  /// paid as 465.11 or 465.12 EUR at 4.30, so either closes it.) Even sides close fully. Otherwise
  /// the smaller side closes fully to the minor unit; on the larger side the transaction where the
  /// value runs out closes a nearest-rounded amount, at most its open one, and newer ones nothing.
  public static func debtConnectionProposal(
    movements: [DebtMovement], selected: Set<DebtMovementKey>, mode: DebtConnectionMode,
    perspective: DebtPerspective? = nil, currency: Currency? = nil, converter: some CurrencyConverter
  ) -> DebtConnectionProposal {
    let chosen = movements.filter { selected.contains($0.key) && $0.openMinor > 0 }.sorted(by: DebtMovement.isOlder)
    let perspective = perspective ?? debtPerspective(chosen) ?? .iLent
    let loans = chosen.filter { $0.direction == perspective.loanDirection }
    let paybacks = chosen.filter { $0.direction != perspective.loanDirection }
    let rateDay = paybacks.last?.day

    // The value of one unit of each currency in the comparison currency.
    let currencies = Set(chosen.map(\.currency))
    let target = currencies.count == 1 ? currencies.first! : currency ?? loans.first?.currency ?? .EUR
    var rates: [Currency: Decimal] = [:]
    var missing: Set<MissingRate> = []
    if !loans.isEmpty, let rateDay {
      for source in currencies {
        if source == target {
          rates[source] = 1
        } else if let rate = converter.rate(from: source, to: target, on: rateDay), rate > 0 {
          rates[source] = rate
        } else {
          missing.insert(MissingRate(from: source, to: target, day: rateDay))
        }
      }
    }
    let comparable = !loans.isEmpty && !paybacks.isEmpty && missing.isEmpty

    // In minor units of `target`, unrounded.
    func value(_ side: [DebtMovement]) -> Decimal {
      side.reduce(Decimal(0)) { $0 + Decimal($1.openMinor) * (rates[$1.currency] ?? 0) }
    }
    let loanValue = value(loans)
    let paybackValue = value(paybacks)
    let step = [loans, paybacks].compactMap { side in side.compactMap { rates[$0.currency] }.min() }.reduce(Decimal(1), max)
    let even = comparable && abs(loanValue - paybackValue) < step

    func full(_ side: [DebtMovement]) -> [DebtConnectionProposal.Item] {
      side.map { .init(movement: $0, closesMinor: $0.openMinor) }
    }
    /// Closes up to `limit`; the oldest always gets at least one minor unit, so the side is never empty.
    func partial(_ side: [DebtMovement], upTo limit: Decimal) -> [DebtConnectionProposal.Item] {
      var left = limit
      return side.enumerated().map { index, movement in
        let rate = rates[movement.currency] ?? 1
        let fits = Decimal(movement.openMinor) * rate <= left
        let amount = fits ? movement.openMinor : min(movement.openMinor, max(index == 0 ? 1 : 0, wholeMinor(left / rate)))
        left = fits ? left - Decimal(amount) * rate : 0
        return .init(movement: movement, closesMinor: amount)
      }
    }

    var loanItems = full(loans)
    var paybackItems = full(paybacks)
    if mode == .keepRestOpen, comparable, !even {
      if loanValue > paybackValue {
        loanItems = partial(loans, upTo: paybackValue)
      } else {
        paybackItems = partial(paybacks, upTo: loanValue)
      }
    }

    let issue: DebtConnectionIssue? =
      if loans.isEmpty { .noLoan }
      else if paybacks.isEmpty { .noPayback }
      else if Set((loanItems + paybackItems).filter { $0.closesMinor > 0 }.map(\.movement.key.txnID)).count < 2 {
        .singleTransaction
      } else if mode == .keepRestOpen, !missing.isEmpty { .missingRate }
      else { nil }
    func money(_ minor: Decimal) -> Money? {
      comparable ? Money(minorUnits: wholeMinor(minor), currency: target) : nil
    }
    return DebtConnectionProposal(
      mode: mode, perspective: perspective, loans: loanItems, paybacks: paybackItems,
      loanTotals: debtOpenTotals(loans), paybackTotals: debtOpenTotals(paybacks), rateDay: rateDay,
      loanValue: money(loanValue), paybackValue: money(paybackValue),
      difference: money(even ? 0 : loanValue - paybackValue), missingRates: missing, issue: issue)
  }

  /// Nearest whole number, banker's rounding like `Money`.
  private static func wholeMinor(_ value: Decimal) -> Int64 {
    var value = value
    var rounded = Decimal()
    NSDecimalRound(&rounded, &value, 0, .bankers)
    return NSDecimalNumber(decimal: rounded).int64Value
  }

  private static func debtOpenTotals(_ movements: [DebtMovement]) -> [Money] {
    let sums = movements.reduce(into: [Currency: Int64]()) { $0[$1.currency, default: 0] += $1.openMinor }
    return Currency.displayOrder.compactMap { currency in
      sums[currency].map { Money(minorUnits: $0, currency: currency) }
    }
  }

  /// The most loans `suggestedDebtLoans` combines.
  public static let suggestedDebtLoanLimit = 12

  /// The open loans that together come closest to the given paybacks at the latest payback's rate:
  /// every combination of the newest `suggestedDebtLoanLimit` loans up to that day is tried; ties go
  /// to fewer, then older loans. Only a preselection; the proposal shows how far off it is. Empty
  /// when the paybacks are not all in one direction, a rate for them is missing or there is no loan.
  public static func suggestedDebtLoans(
    for paybacks: Set<DebtMovementKey>, movements: [DebtMovement], converter: some CurrencyConverter
  ) -> Set<DebtMovementKey> {
    let chosen = movements.filter { paybacks.contains($0.key) && $0.openMinor > 0 }.sorted(by: DebtMovement.isOlder)
    guard let latest = chosen.last, chosen.allSatisfy({ $0.direction == latest.direction }) else { return [] }
    func value(_ movement: DebtMovement) -> Decimal? {
      if movement.currency == latest.currency { return Decimal(movement.openMinor) }
      return converter.rate(from: movement.currency, to: latest.currency, on: latest.day).map { Decimal(movement.openMinor) * $0 }
    }
    let values = chosen.compactMap(value)
    guard values.count == chosen.count else { return [] }
    let target = values.reduce(0, +)
    let paid = Set(chosen.map(\.key.txnID))
    let loans = movements
      .filter {
        $0.direction != latest.direction && $0.openMinor > 0 && $0.day <= latest.day && !paid.contains($0.key.txnID)
      }
      .sorted(by: DebtMovement.isOlder)
      .compactMap { movement in value(movement).map { (key: movement.key, value: $0) } }
      .suffix(suggestedDebtLoanLimit)
    let options = Array(loans)
    guard !options.isEmpty else { return [] }
    // sums[mask] = value of the loans whose bits are set; bit 0 is the oldest.
    var sums = [Decimal](repeating: 0, count: 1 << options.count)
    var best = 1
    for mask in 1..<sums.count {
      let lowest = mask.trailingZeroBitCount
      sums[mask] = sums[mask & (mask - 1)] + options[lowest].value
      let gap = abs(sums[mask] - target)
      let bestGap = abs(sums[best] - target)
      if gap < bestGap || (gap == bestGap && mask.nonzeroBitCount < best.nonzeroBitCount) { best = mask }
    }
    return Set(options.indices.filter { best & (1 << $0) != 0 }.map { options[$0].key })
  }
}
