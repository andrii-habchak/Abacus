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
/// a stored one. No view yet (docs/status/N11a.md).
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
    public let dayText: String
    public let accountName: String
    /// The open amount, without sign.
    public let openText: String
    /// "of €430.00" when part of it is closed already.
    public let totalText: String?
    public let isSelected: Bool
    /// "Closes €230.00, €200.00 stays open" for a selected row the connection does not close fully.
    public let closesText: String?
  }

  public let debtID: Debt.ID
  /// The stored connection being edited; nil = a new one.
  public let editing: DebtSettlement.ID?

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

  /// After a save or disconnect; `DebtsModel.connectionModel` reloads the tab here.
  @ObservationIgnored public var onDataChange: (@MainActor () async -> Void)?

  @ObservationIgnored private let dependencies: DebtsDependencies
  private var book: DebtBook = .empty
  private var stored: DebtSettlement?
  private var converter: any CurrencyConverter = NoRates()

  public init(dependencies: DebtsDependencies, debtID: Debt.ID, editing: DebtSettlement.ID? = nil) {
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
        let basis = movements.filter { selected.contains($0.key) }
        perspective = Calc.debtPerspective(basis.isEmpty ? movements : basis) ?? .iLent
      }
      if movements != previous { mode = nil }
      select(selected.intersection(movements.map(\.key)))
      phase = .loaded
    } catch {
      phase = .failed("Couldn't load the debt: \(error.localizedDescription)")
    }
  }

  public func toggle(_ key: DebtMovementKey) {
    guard movements.contains(where: { $0.key == key }) else { return }
    select(selected.symmetricDifference([key]))
  }

  public func setPerspective(_ value: DebtPerspective) {
    guard value != perspective else { return }
    perspective = value
    mode = nil
  }

  /// Replaces the selected loans with those that come closest to the selected paybacks.
  public func suggestLoans() {
    let paybacks = Set(movements.filter { isPayback($0) && selected.contains($0.key) }.map(\.key))
    let loans = Calc.suggestedDebtLoans(for: paybacks, movements: movements, converter: converter)
    if !loans.isEmpty { select(paybacks.union(loans)) }
  }

  private func select(_ keys: Set<DebtMovementKey>) {
    guard keys != selected else { return }
    selected = keys
    mode = nil
  }

  private func isPayback(_ movement: DebtMovement) -> Bool { movement.direction != perspective.loanDirection }

  /// Open loans and paybacks, newest first.
  public var loans: [Row] { rows { !isPayback($0) } }
  public var paybacks: [Row] { rows(isPayback) }

  private func rows(_ included: (DebtMovement) -> Bool) -> [Row] {
    let format = dependencies.format
    let names = Dictionary(book.accounts.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
    let txns = Dictionary(book.txns.map { ($0.txn.id, $0.txn) }, uniquingKeysWith: { first, _ in first })
    let proposal = self.proposal
    let items = Dictionary((proposal.loans + proposal.paybacks).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    return movements.filter(included).map { movement in
      func money(_ minor: Int64) -> String { format.money(Money(minorUnits: minor, currency: movement.currency)) }
      let txn = txns[movement.key.txnID]
      let rest = items[movement.key].flatMap { item in
        item.restMinor > 0 ? "Closes \(money(item.closesMinor)), \(money(item.restMinor)) stays open" : nil
      }
      return Row(
        id: movement.key, title: [txn?.payee, txn?.note].compactMap(\.self).first { !$0.isEmpty } ?? "Transaction",
        dayText: format.day(movement.day), accountName: names[movement.key.accountID] ?? "",
        openText: money(movement.openMinor), totalText: movement.closedMinor > 0 ? "of \(money(movement.totalMinor))" : nil,
        isSelected: selected.contains(movement.key), closesText: rest)
    }
  }

  // MARK: Difference and decision (R-DEBT-25)

  /// With the chosen mode; before a choice as "Fully paid back" (nothing is saved without one).
  public var proposal: DebtConnectionProposal {
    Calc.debtConnectionProposal(
      movements: movements, selected: selected, mode: mode ?? .fullyPaidBack, perspective: perspective,
      converter: converter)
  }

  private var hasBothSides: Bool {
    let proposal = self.proposal
    return !proposal.loans.isEmpty && !proposal.paybacks.isEmpty
  }

  /// The choices to show; empty while a side is missing or when the sides are even.
  public var offeredModes: [DebtConnectionMode] {
    hasBothSides && !proposal.isEven ? proposal.allowedModes : []
  }

  /// "The loans are zł151.00 more than the paybacks (rate of 12 Dec 2026)"; nil without both sides.
  public var differenceText: String? {
    let proposal = self.proposal
    guard hasBothSides, let day = proposal.rateDay else { return nil }
    let dayText = dependencies.format.day(day)
    guard let difference = proposal.difference else {
      let pairs = proposal.missingRates.map { "\($0.from.rawValue) → \($0.to.rawValue)" }.sorted().joined(separator: ", ")
      return "No rate for \(pairs) on \(dayText), so the two sides can't be compared."
    }
    let converted = Set((proposal.loanTotals + proposal.paybackTotals).map(\.currency)).count > 1
    let rate = converted ? " (rate of \(dayText))" : ""
    if proposal.isEven { return "Loans and paybacks match\(rate)." }
    let amount = dependencies.format.money(Money(minorUnits: abs(difference.minorUnits), currency: difference.currency))
    return difference.minorUnits > 0
      ? "The loans are \(amount) more than the paybacks\(rate)."
      : "The paybacks are \(amount) more than the loans\(rate)."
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
  public func connectionModel(debtID: Debt.ID, editing: DebtSettlement.ID? = nil) -> DebtConnectionModel {
    let model = DebtConnectionModel(dependencies: dependencies, debtID: debtID, editing: editing)
    model.onDataChange = { [weak self] in
      await self?.load()
      await self?.onDataChange?()
    }
    return model
  }

  /// Status per transaction of the debt (R-DEBT-26), for its transaction rows. Replays the debt's
  /// transactions: read it once per load, not per row.
  public func paybackStatuses(of debtID: Debt.ID) -> [Txn.ID: DebtPaybackStatus] {
    Calc.debtPaybackStatuses(Calc.debtMovements(book, debtID: debtID, calendar: format.calendar))
  }
}
