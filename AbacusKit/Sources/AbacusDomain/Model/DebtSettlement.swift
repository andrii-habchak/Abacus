import Foundation
import SQLiteData

// MARK: - Connected loans and paybacks (R-DEBT-23…27, D76)

/// One connection between loans and the paybacks that return them, inside one debt. Many-to-many: a
/// settlement holds any number of transactions of both directions in any currencies, and a
/// transaction may be in several settlements as long as its closed amounts stay within its own.
@Table("debtSettlements")
public struct DebtSettlement: Hashable, Identifiable, Sendable {
  public let id: UUID
  public var debtID: Debt.ID
  public var note: String
  public var createdAt: Date

  public init(id: UUID = UUID(), debtID: Debt.ID, note: String = "", createdAt: Date = Date()) {
    self.id = id
    self.debtID = debtID
    self.note = note
    self.createdAt = Date(timeIntervalSince1970: createdAt.timeIntervalSince1970.rounded(.down))
  }
}

/// How much of one transaction a settlement closes. `amountMinor` is positive, in the currency of
/// the debt's linked account `accountID` the transaction touches; its direction is that of the
/// transaction's effect on that account. `txnID` has no foreign key: a settlement with a missing
/// or changed transaction is recognised as broken, ignored by the calculators and removed.
@Table("debtSettlementLines")
public struct DebtSettlementLine: Hashable, Identifiable, Sendable {
  public let id: UUID
  public var settlementID: DebtSettlement.ID
  public var txnID: Txn.ID
  public var accountID: Account.ID
  public var amountMinor: Int64

  public init(
    id: UUID = UUID(), settlementID: DebtSettlement.ID, txnID: Txn.ID, accountID: Account.ID, amountMinor: Int64
  ) {
    self.id = id
    self.settlementID = settlementID
    self.txnID = txnID
    self.accountID = accountID
    self.amountMinor = amountMinor
  }
}
