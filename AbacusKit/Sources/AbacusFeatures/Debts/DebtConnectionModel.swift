import AbacusDomain
import Foundation
import Observation

extension DebtPaybackStatus {
  /// R-DEBT-26.
  public var title: String {
    switch self {
    case .open: "Open"
    case .partlyPaidBack: "Partly paid back"
    case .paidBack: "Paid back"
    }
  }
}

extension DebtConnectionMode {
  public var title: String {
    switch self {
    case .fullyPaidBack: "Fully paid back"
    case .keepRestOpen: "Keep the rest open"
    }
  }
}

/// The draft of one connection between loans and paybacks of a debt (R-DEBT-23…27): pick
/// transactions on both sides, see the difference, decide what happens to it, save; or disconnect
/// a stored one. Shown by `ConnectPaybackSheet` (docs/status/N11b.md).
@MainActor
@Observable
public final class DebtConnectionModel {
  public enum Phase: Equatable, Sendable {
    case idle, loading, loaded
    case failed(String)
  }

  /// A transaction that can be picked.
  public struct Row: Hashable, Sendable, Identifiable {
    public let id: DebtMovementKey
    /// The payee, else the note, else "Transaction".
    public let title: String
    /// "10 Sep 2026 · Anna (EUR)".
    public let detail: String
    /// The open amount: "430.00 EUR".
    public let openText: String
    /// "of 500.00 EUR" when part of it is closed already.
    public let totalText: String?
    public let isSelected: Bool
    /// The status after saving the current selection (R-DEBT-26); the present one while that depends
    /// on a choice not made yet.
    public let status: DebtPaybackStatus
    /// "149.00 PLN stays open" for a selected row the connection does not close fully.
    public let restText: String?
  }

  /// The two selected sides next to each other.
  public struct Comparison: Hashable, Sendable {
    public enum Verdict: Hashable, Sendable { case even, short, over }
    /// "2,000.00 PLN lent · 430.00 EUR back = 1,849.00 PLN at 4.30".
    public let text: String
    /// Nil while a side is missing or can't be compared.
    public let verdict: Verdict?
    /// "151.00 PLN short", "20.00 PLN over", "Even".
    public let verdictText: String?
  }

  /// The person's whole debt once this is saved.
  public enum Outcome: Hashable, Sendable {
    /// Something is not picked yet.
    case incomplete
    /// It depends on the choice about the difference.
    case undecided
    case settledUp
    /// What stays, per currency, in the display sign (R-DEBT-21).
    case open([OpenBalance])
  }

  public struct OpenBalance: Hashable, Sendable, Identifiable {
    public let money: Money
    /// "−151.00 PLN".
    public let text: String
    /// "you lent" / "you borrowed".
    public let label: String
    public var tone: DebtSign.Tone { DebtSign.tone(money) }
    public var id: Currency { money.currency }
  }

  public let debtID: Debt.ID
  /// The stored connection being edited; nil = a new one.
  public let editing: DebtSettlement.ID?
  /// Ticked when the window opens (a transaction it was opened from).
  @ObservationIgnored private let preselected: Txn.ID?

  public private(set) var phase: Phase = .idle
  public private(set) var movements: [DebtMovement] = []
  public private(set) var selected: Set<DebtMovementKey> = []
  /// Whose loans they are; judged from the oldest open transaction, the user may switch it.
  public private(set) var perspective: DebtPerspective = .iLent
  /// The answer for a difference (R-DEBT-25). Never preset, and asked again after the selection
  /// changes, because the difference is another one then.
  public var mode: DebtConnectionMode?
  public var note = ""
  public private(set) var isSaving = false
  public private(set) var errorMessage: String?
  public private(set) var personName = ""
  /// The rates of the payback's day are being fetched.
  public var isFetchingRates: Bool { rateRequests > 0 }

  /// After a save or disconnect; `DebtsModel.connectionModel` reloads the tab here.
  @ObservationIgnored public var onDataChange: (@MainActor () async -> Void)?
  /// Closes the window; called as soon as the data is stored, before the screens reload.
  @ObservationIgnored public var onClose: (@MainActor () -> Void)?

  @ObservationIgnored private let dependencies: DebtsDependencies
  private var book: DebtBook = .empty
  private var stored: DebtSettlement?
  private var converter: any CurrencyConverter = NoRates()
  private var titles: [Txn.ID: String] = [:]
  private var accountNames: [Account.ID: String] = [:]
  /// The debt's balances without the edited connection, stored sign.
  private var baseline: [Currency: Int64] = [:]
  private var rateRequests = 0
  @ObservationIgnored private var requestedDays: Set<Day> = []
  @ObservationIgnored private(set) var ratesTask: Task<Void, Never>?

  public init(
    dependencies: DebtsDependencies, debtID: Debt.ID, editing: DebtSettlement.ID? = nil, preselecting: Txn.ID? = nil
  ) {
    preselected = preselecting
    self.dependencies = dependencies
    self.debtID = debtID
    self.editing = editing
  }

  // MARK: Loading and picking

  public func load() async {
    if phase != .loaded { phase = .loading }
    do {
      let first = phase != .loaded
      book = try await dependencies.debts.book()
      converter = await dependencies.converter()
      let previous = movements
      movements = Calc.debtMovements(book, debtID: debtID, excluding: editing, calendar: dependencies.format.calendar)
        .filter { $0.openMinor > 0 }
      readBook()
      if first {
        if let editing {
          guard let settlement = book.settlements.first(where: { $0.id == editing }) else {
            phase = .failed("This connection no longer exists.")
            return
          }
          stored = settlement
          note = settlement.note
          selected = Set(
            book.settlementLines.filter { $0.settlementID == editing }
              .map { DebtMovementKey(txnID: $0.txnID, accountID: $0.accountID) })
        }
        if let preselected { selected.formUnion(movements.filter { $0.key.txnID == preselected }.map(\.key)) }
        let basis = movements.filter { selected.contains($0.key) }
        // One preselected transaction says nothing about who lent; the debt's oldest open one does.
        perspective = Calc.debtPerspective(editing == nil || basis.isEmpty ? movements : basis) ?? .iLent
      }
      if movements != previous { mode = nil }
      select(selected.intersection(movements.map(\.key)))
      phase = .loaded
      requestRates()
    } catch {
      phase = .failed("Couldn't load the debt: \(error.localizedDescription)")
    }
  }

  private func readBook() {
    personName = book.debt(debtID)?.personName.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    accountNames = Dictionary(book.accounts.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
    let used = Set(movements.map(\.key.txnID))
    titles = Dictionary(
      book.txns.filter { used.contains($0.txn.id) }.map { ($0.txn.id, $0.txn.connectionTitle ?? "Transaction") },
      uniquingKeysWith: { first, _ in first })
    var others = book
    others.settlements.removeAll { $0.id == editing }
    others.settlementLines.removeAll { $0.settlementID == editing }
    baseline = others.balances(of: debtID, calendar: dependencies.format.calendar)
      .reduce(into: [:]) { $0[$1.currency] = $1.minorUnits }
  }

  /// R-DEBT-25 compares at the rate of the latest payback's day, which may be older than the rates
  /// in use so far. Each day is asked for once; days known already cost nothing.
  private func requestRates() {
    guard let request = dependencies.requestRates,
      let day = movements.filter({ isPayback($0) && selected.contains($0.key) }).map(\.day).max(),
      Set(movements.map(\.currency)).count > 1, requestedDays.insert(day).inserted
    else { return }
    rateRequests += 1
    ratesTask = Task {
      await request([day])
      let before = proposal
      converter = await dependencies.converter()
      rateRequests -= 1
      // "Keep the rest open" was the answer for another difference.
      if mode == .keepRestOpen, proposal != before { mode = nil }
    }
  }

  public func toggle(_ key: DebtMovementKey) {
    guard movements.contains(where: { $0.key == key }) else { return }
    errorMessage = nil
    select(selected.symmetricDifference([key]))
  }

  public func setPerspective(_ value: DebtPerspective) {
    guard value != perspective else { return }
    perspective = value
    mode = nil
    requestRates()
  }

  /// Whether both readings hold: some money given came back later, and some money received was
  /// given back later. Otherwise only one side can be the loans and no switch is shown.
  public var canSwitchPerspective: Bool {
    func holds(_ value: DebtPerspective) -> Bool {
      let loans = movements.filter { $0.direction == value.loanDirection }.map(\.occurredAt)
      let paybacks = movements.filter { $0.direction != value.loanDirection }.map(\.occurredAt)
      guard let first = loans.min(), let last = paybacks.max() else { return false }
      return first < last
    }
    return DebtPerspective.allCases.allSatisfy(holds)
  }

  public func switchPerspective() { setPerspective(perspective == .iLent ? .iBorrowed : .iLent) }

  /// "Suggest loans" is offered once a payback is ticked.
  public var canSuggestLoans: Bool {
    movements.contains { isPayback($0) && selected.contains($0.key) } && movements.contains { !isPayback($0) }
  }

  /// Replaces the selected loans with those that come closest to the selected paybacks.
  public func suggestLoans() {
    let paybacks = Set(movements.filter { isPayback($0) && selected.contains($0.key) }.map(\.key))
    let loans = Calc.suggestedDebtLoans(for: paybacks, movements: movements, converter: converter)
    if loans.isEmpty {
      errorMessage = "No open loan before this payback can be compared with it."
    } else {
      errorMessage = nil
      select(paybacks.union(loans))
    }
  }

  private func select(_ keys: Set<DebtMovementKey>) {
    guard keys != selected else { return }
    selected = keys
    mode = nil
    requestRates()
  }

  private func isPayback(_ movement: DebtMovement) -> Bool { movement.direction != perspective.loanDirection }

  /// Open loans and paybacks, newest first.
  public var loans: [Row] { rows { !isPayback($0) } }
  public var paybacks: [Row] { rows(isPayback) }

  private func rows(_ included: (DebtMovement) -> Bool) -> [Row] {
    let format = dependencies.format
    let closes = self.closes
    return movements.filter(included).map { movement in
      func money(_ minor: Int64) -> String { format.codeMoney(Money(minorUnits: minor, currency: movement.currency)) }
      let isSelected = selected.contains(movement.key)
      let closed = closes[movement.key]
      let after = movement.closedMinor + (closed ?? 0)
      let rest = movement.totalMinor - after
      return Row(
        id: movement.key, title: titles[movement.key.txnID] ?? "Transaction",
        detail: "\(format.day(movement.day)) · \(accountNames[movement.key.accountID] ?? "")",
        openText: money(movement.openMinor),
        totalText: movement.closedMinor > 0 ? "of \(money(movement.totalMinor))" : nil, isSelected: isSelected,
        status: after == 0 ? .open : rest == 0 ? .paidBack : .partlyPaidBack,
        restText: closed != nil && rest > 0 ? "\(money(rest)) stays open" : nil)
    }
  }

  /// What each selected transaction closes, as far as it is certain: with both answers still
  /// possible only the amounts they agree on. Empty while the selection can't be saved at all.
  private var closes: [DebtMovementKey: Int64] {
    func amounts(_ proposal: DebtConnectionProposal) -> [DebtMovementKey: Int64] {
      guard proposal.issue == nil else { return [:] }
      return Dictionary((proposal.loans + proposal.paybacks).map { ($0.id, $0.closesMinor) }, uniquingKeysWith: { first, _ in first })
    }
    let chosen = amounts(proposal)
    guard needsChoice, proposal.allowedModes.count > 1 else { return chosen }
    let other = amounts(proposal(.keepRestOpen))
    return chosen.filter { other[$0.key] == $0.value }
  }

  // MARK: Difference and decision (R-DEBT-25)

  /// With the chosen mode; before a choice as "Fully paid back" (nothing is saved without one).
  public var proposal: DebtConnectionProposal { proposal(mode ?? .fullyPaidBack) }

  private func proposal(_ mode: DebtConnectionMode) -> DebtConnectionProposal {
    Calc.debtConnectionProposal(
      movements: movements, selected: selected, mode: mode, perspective: perspective, converter: converter)
  }

  /// The sides differ (or can't be compared) and the user has not decided yet.
  public var needsChoice: Bool { hasBothSides && !proposal.isEven && mode == nil }

  private var hasBothSides: Bool {
    let proposal = self.proposal
    return !proposal.loans.isEmpty && !proposal.paybacks.isEmpty
  }

  /// The choices to show; empty while a side is missing or when the sides are even.
  public var offeredModes: [DebtConnectionMode] {
    hasBothSides && !proposal.isEven ? proposal.allowedModes : []
  }

  /// What a choice does to the difference, under its button.
  public func detail(of mode: DebtConnectionMode) -> String {
    let format = dependencies.format
    switch mode {
    case .fullyPaidBack:
      guard let difference = proposal.difference else { return "Everything ticked closes" }
      return "Everything ticked closes, the \(format.codeMoney(difference)) difference is dropped"
    case .keepRestOpen:
      let proposal = proposal(.keepRestOpen)
      let rest = (proposal.loans + proposal.paybacks).filter { $0.restMinor > 0 }
        .reduce(into: [Currency: Int64]()) { $0[$1.movement.currency, default: 0] += $1.restMinor }
      return "\(format.codeMoney(rest)) stays open"
    }
  }

  /// Why only "Fully paid back" is offered; nil when the sides can be compared.
  public var missingRateText: String? {
    let proposal = self.proposal
    guard hasBothSides, !proposal.missingRates.isEmpty, let day = proposal.rateDay else { return nil }
    let dayText = dependencies.format.day(day)
    if isFetchingRates { return "Getting the rates of \(dayText)…" }
    let pairs = proposal.missingRates.map { "\($0.from.rawValue) → \($0.to.rawValue)" }.sorted().joined(separator: ", ")
    return "No rate for \(pairs) on \(dayText), so the two sides can't be compared."
  }

  /// The selected sides; nil while nothing is ticked.
  public var comparison: Comparison? {
    let proposal = self.proposal
    let format = dependencies.format
    let iLent = perspective == .iLent
    func side(_ totals: [Money], _ value: Money?, _ verb: String) -> String? {
      guard !totals.isEmpty else { return nil }
      let text = totals.map(format.codeMoney).joined(separator: " + ") + " " + verb
      guard let value, totals != [value] else { return text }
      return text + " = " + format.codeMoney(value)
    }
    var text = [
      side(proposal.loanTotals, proposal.loanValue, iLent ? "lent" : "borrowed"),
      side(proposal.paybackTotals, proposal.paybackValue, iLent ? "back" : "paid back"),
    ].compactMap(\.self).joined(separator: " · ")
    guard !text.isEmpty else { return nil }
    guard let difference = proposal.difference, let day = proposal.rateDay else {
      return Comparison(text: text, verdict: nil, verdictText: nil)
    }
    let foreign = Set((proposal.loanTotals + proposal.paybackTotals).map(\.currency)).subtracting([difference.currency])
    if foreign.count == 1, let source = foreign.first, let rate = converter.rate(from: source, to: difference.currency, on: day) {
      text += " at " + rate.formatted(.number.precision(.fractionLength(2...(rate < 0.1 ? 6 : 4))).locale(format.locale))
    } else if !foreign.isEmpty {
      text += " at the rates of \(format.day(day))"
    }
    if proposal.isEven { return Comparison(text: text, verdict: .even, verdictText: "Even") }
    let amount = format.codeMoney(difference)
    return difference.minorUnits > 0
      ? Comparison(text: text, verdict: .short, verdictText: "\(amount) short")
      : Comparison(text: text, verdict: .over, verdictText: "\(amount) over")
  }

  /// The debt after saving, from its real balances: opening balances, manual records and
  /// transactions that are not ticked count too.
  public var outcome: Outcome {
    guard hasBothSides, proposal.issue == nil else { return .incomplete }
    if needsChoice { return .undecided }
    var sums = baseline
    for item in proposal.loans + proposal.paybacks {
      let sign: Int64 = item.movement.direction == .toThem ? -1 : 1
      sums[item.movement.currency, default: 0] += sign * item.closesMinor
    }
    let open = Currency.displayOrder.compactMap { currency -> OpenBalance? in
      guard let minor = sums[currency], minor != 0 else { return nil }
      let money = Money(minorUnits: minor, currency: currency)
      return OpenBalance(
        money: money, text: DebtSign.text(stored: money, magnitude: dependencies.format.codeMoney),
        label: DebtSign.label(stored: minor))
    }
    return open.isEmpty ? .settledUp : .open(open)
  }

  /// What is still missing before Connect works; nil when nothing is.
  public var hint: String? {
    guard phase == .loaded else { return nil }
    if !hasBothSides {
      return perspective == .iLent
        ? "Tick what you lent and what came back." : "Tick what you borrowed and what you paid back."
    }
    if proposal.issue == .singleTransaction { return "This is one transfer between their accounts. Tick another transaction." }
    return needsChoice ? "Choose what happens to the difference." : nil
  }

  public var canSave: Bool {
    phase == .loaded && !isSaving && proposal.issue == nil && (proposal.isEven || mode != nil)
  }

  // MARK: Saving

  /// True when stored. The store checks again; when the data changed meanwhile the draft reloads.
  @discardableResult
  public func save() async -> Bool {
    guard canSave else { return false }
    var settlement = stored ?? DebtSettlement(debtID: debtID)
    settlement.note = note.trimmingCharacters(in: .whitespacesAndNewlines)
    let lines = proposal.lines(settlementID: settlement.id)
    let saved = await perform { try await self.dependencies.debts.save(settlement, lines: lines) }
    if saved { stored = settlement } else { await load() }
    return saved
  }

  /// R-DEBT-27: removes the edited connection; its transactions are open again.
  @discardableResult
  public func disconnect() async -> Bool {
    guard let editing, !isSaving else { return false }
    return await perform { try await self.dependencies.debts.deleteSettlement(editing) }
  }

  private func perform(_ work: @MainActor () async throws -> Void) async -> Bool {
    isSaving = true
    defer { isSaving = false }
    do {
      try await work()
      errorMessage = nil
      onClose?()
      await onDataChange?()
      return true
    } catch DebtRepositoryError.invalidSettlement {
      errorMessage = "These transactions changed meanwhile. Check the selection and save again."
    } catch {
      errorMessage = "Couldn't save: \(error.localizedDescription)"
    }
    return false
  }
}

extension DebtsModel {
  /// A draft on this tab's data; saving or disconnecting reloads the tab and the rest of the app.
  public func connectionModel(
    debtID: Debt.ID, editing: DebtSettlement.ID? = nil, preselecting: Txn.ID? = nil
  ) -> DebtConnectionModel {
    let model = DebtConnectionModel(
      dependencies: dependencies, debtID: debtID, editing: editing, preselecting: preselecting)
    model.onDataChange = { [weak self] in
      await self?.load()
      await self?.onDataChange?()
    }
    return model
  }

  /// Status per transaction of the debt (R-DEBT-26), for its transaction rows. Replays the debt's
  /// transactions once per load.
  public func paybackStatuses(of debtID: Debt.ID) -> [Txn.ID: DebtPaybackStatus] {
    Calc.debtPaybackStatuses(movements(of: debtID))
  }
}
