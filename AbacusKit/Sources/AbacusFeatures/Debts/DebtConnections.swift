import AbacusDomain
import Foundation

/// A stored connection of loans and paybacks with what a screen says about it (R-DEBT-23): the
/// Debts tab's "Connections" card and the editor's line.
public struct DebtConnection: Hashable, Sendable, Identifiable {
  public struct Item: Hashable, Sendable, Identifiable {
    public let id: DebtMovementKey
    /// The payee, else the note; nil when both are empty.
    public let title: String?
    public let occurredAt: Date
    public let day: Day
    public let accountName: String
    /// What this connection closes of the transaction.
    public let closed: Money
    public let total: Money
  }

  public let settlement: DebtSettlement
  public let perspective: DebtPerspective
  /// Oldest first.
  public let loans: [Item]
  public let paybacks: [Item]

  public var id: DebtSettlement.ID { settlement.id }

  /// What disconnecting adds to the debt's balances, in the stored sign (R-DEBT-24 undone).
  var reopened: [Currency: Int64] {
    let sign: Int64 = perspective == .iLent ? 1 : -1
    return (loans.map { ($0.closed, sign) } + paybacks.map { ($0.closed, -sign) })
      .reduce(into: [:]) { $0[$1.0.currency, default: 0] += $1.0.minorUnits * $1.1 }
  }
}

extension Txn {
  /// How a connection names the transaction; nil without payee and note.
  var connectionTitle: String? {
    [payee, note].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty }
  }
}

extension DebtBook {
  /// The valid connections among `movements` (all of one debt's), latest transaction first.
  func connections(among movements: [DebtMovement]) -> [DebtConnection] {
    let valid = Set(movements.flatMap(\.settlementIDs))
    guard !valid.isEmpty else { return [] }
    let byKey = Dictionary(movements.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
    let names = Dictionary(accounts.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
    let named = Set(settlementLines.map(\.txnID))
    let titles = Dictionary(
      txns.filter { named.contains($0.txn.id) }.map { ($0.txn.id, $0.txn.connectionTitle) },
      uniquingKeysWith: { first, _ in first })
    let lines = Dictionary(grouping: settlementLines, by: \.settlementID)
    return settlements.filter { valid.contains($0.id) }.map { settlement in
      var closed: [DebtMovementKey: Int64] = [:]
      for line in lines[settlement.id] ?? [] {
        closed[DebtMovementKey(txnID: line.txnID, accountID: line.accountID), default: 0] += line.amountMinor
      }
      let used = closed.keys.compactMap { byKey[$0] }
        .sorted { ($0.occurredAt, $0.key.txnID.uuidString) < ($1.occurredAt, $1.key.txnID.uuidString) }
      let perspective = Calc.debtPerspective(used) ?? .iLent
      func items(_ included: (DebtMovement) -> Bool) -> [DebtConnection.Item] {
        used.filter(included).map { movement in
          DebtConnection.Item(
            id: movement.key, title: titles[movement.key.txnID] ?? nil, occurredAt: movement.occurredAt,
            day: movement.day, accountName: names[movement.key.accountID] ?? "",
            closed: Money(minorUnits: closed[movement.key] ?? 0, currency: movement.currency),
            total: Money(minorUnits: movement.totalMinor, currency: movement.currency))
        }
      }
      return DebtConnection(
        settlement: settlement, perspective: perspective,
        loans: items { $0.direction == perspective.loanDirection },
        paybacks: items { $0.direction != perspective.loanDirection })
    }
    .sorted { a, b in
      let x = (a.loans + a.paybacks).map(\.occurredAt).max() ?? .distantPast
      let y = (b.loans + b.paybacks).map(\.occurredAt).max() ?? .distantPast
      return (x, a.settlement.createdAt, a.id.uuidString) > (y, b.settlement.createdAt, b.id.uuidString)
    }
  }
}

extension ManageFormat {
  /// "2,000.00 PLN": connections put two currencies side by side, so they name the code. The
  /// magnitude only.
  func codeMoney(_ money: Money) -> String {
    let value = money.minorUnits < 0 ? money.negated : money
    return value.decimal.formatted(.number.precision(.fractionLength(2)).locale(locale)) + " " + money.currency.rawValue
  }

  /// "2,000.00 PLN + 50.00 EUR", currencies in display order.
  func codeMoney(_ sums: [Currency: Int64]) -> String {
    Currency.displayOrder.compactMap { currency in
      sums[currency].map { codeMoney(Money(minorUnits: $0, currency: currency)) }
    }
    .joined(separator: " + ")
  }
}

extension DebtPerspective {
  /// The two columns of a connection.
  public var loansTitle: String { self == .iLent ? "You lent" : "You borrowed" }
  public var paybacksTitle: String { self == .iLent ? "Paid back" : "You paid back" }
}

// MARK: - Debts tab

extension DebtsModel {
  /// One line of a connection in the card.
  public struct ConnectionItem: Hashable, Sendable, Identifiable {
    public let id: DebtMovementKey
    public let title: String
    /// "10 Sep 2026 · Anna (EUR)".
    public let detail: String
    /// What the connection closes: "430.00 EUR".
    public let amountText: String
    /// "of 500.00 EUR" when it closes only a part.
    public let totalText: String?
  }

  public struct ConnectionRow: Hashable, Sendable, Identifiable {
    public let id: DebtSettlement.ID
    public let loansTitle: String
    public let paybacksTitle: String
    public let loans: [ConnectionItem]
    public let paybacks: [ConnectionItem]
    public let note: String
  }

  /// The selected person's connections, latest first (R-DEBT-23).
  public var selectedConnections: [ConnectionRow] {
    guard let debt = selectedDebt else { return [] }
    let format = self.format
    func items(_ items: [DebtConnection.Item]) -> [ConnectionItem] {
      items.map { item in
        ConnectionItem(
          id: item.id, title: item.title ?? "Transaction", detail: "\(format.day(item.day)) · \(item.accountName)",
          amountText: format.codeMoney(item.closed),
          totalText: item.closed == item.total ? nil : "of \(format.codeMoney(item.total))")
      }
    }
    return connections(of: debt.id).map { connection in
      ConnectionRow(
        id: connection.id, loansTitle: connection.perspective.loansTitle,
        paybacksTitle: connection.perspective.paybacksTitle, loans: items(connection.loans),
        paybacks: items(connection.paybacks), note: connection.settlement.note)
    }
  }

  func connections(of debtID: Debt.ID) -> [DebtConnection] {
    book.settlements.isEmpty ? [] : book.connections(among: movements(of: debtID))
  }

  /// "Connect payback…" needs something open on both sides; a settled debt is reopened first, like
  /// for a new record.
  public func canConnect(_ debtID: Debt.ID) -> Bool {
    guard let debt = book.debts.first(where: { $0.id == debtID }), !debt.isSettled else { return false }
    let open = movements(of: debtID).filter { $0.openMinor > 0 }
    return Set(open.map(\.direction)).count == 2
  }

  /// Opens the window (`connection`) for a new connection, or for a stored one.
  public func beginConnect(_ debtID: Debt.ID, editing: DebtSettlement.ID? = nil) {
    guard let debt = book.debts.first(where: { $0.id == debtID }), !debt.isSettled else { return }
    let model = connectionModel(debtID: debtID, editing: editing)
    model.onClose = { [weak self] in self?.connection = nil }
    connection = model
  }

  /// From outside the tab (the dashboard widget): loads first when the tab was never opened, and
  /// shows the person behind the window.
  public func connect(debtID: Debt.ID) async {
    if phase != .loaded { await load() }
    guard let debt = book.debts.first(where: { $0.id == debtID }) else { return }
    search = ""
    filter = debt.isSettled ? .settled : .active
    selectedPerson = debt.personKey
    beginConnect(debtID)
  }

  /// What "Disconnect" says before it does it (R-DEBT-27).
  public func disconnectMessage(_ id: DebtSettlement.ID) -> String {
    guard let settlement = book.settlements.first(where: { $0.id == id }),
      let connection = connections(of: settlement.debtID).first(where: { $0.id == id })
    else { return "The transactions stay." }
    func sum(_ items: [DebtConnection.Item]) -> String {
      format.codeMoney(items.reduce(into: [:]) { $0[$1.closed.currency, default: 0] += $1.closed.minorUnits })
    }
    let verb = connection.perspective == .iLent ? "lent" : "borrowed"
    var text = "\(sum(connection.loans)) \(verb) and \(sum(connection.paybacks)) paid back open again. The transactions stay."
    if let debt = book.debt(settlement.debtID), debt.isSettled, reopensDebt(connection, debtID: debt.id) {
      text += " \(debt.personName)'s debt is marked settled; it opens again too."
    }
    return text
  }

  /// D77: a settled debt opens again when it is not at zero without the connection.
  private func reopensDebt(_ connection: DebtConnection, debtID: Debt.ID) -> Bool {
    var sums = connection.reopened
    for balance in book.balances(of: debtID, calendar: format.calendar) {
      sums[balance.currency, default: 0] += balance.minorUnits
    }
    return sums.values.contains { $0 != 0 }
  }
}
