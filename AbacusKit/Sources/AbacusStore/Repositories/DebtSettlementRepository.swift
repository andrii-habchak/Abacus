import AbacusDomain
import Foundation
import SQLiteData

/// Connected loans and paybacks (R-DEBT-23…27; docs/status/N11a.md).
extension SQLiteDebtRepository {
  /// Inserts the connection or replaces it with its lines. Checked against the data as it is inside
  /// the write transaction; amounts closed by *other* connections count, the edited one's do not.
  public func save(_ settlement: DebtSettlement, lines: [DebtSettlementLine]) async throws {
    try await database.write { db in
      let id = settlement.id
      let lines = lines.map { line in
        var line = line
        line.settlementID = id
        return line
      }
      let book = try Self.book(db)
      guard Calc.canSaveDebtSettlement(settlement, lines: lines, in: book) else {
        throw DebtRepositoryError.invalidSettlement
      }
      try DebtSettlementLine.where { $0.settlementID.eq(id) }.delete().execute(db)
      try DebtSettlement.upsert { DebtSettlement.Draft(settlement) }.execute(db)
      try DebtSettlementLine.insert { lines }.execute(db)
    }
  }

  public func deleteSettlement(_ id: DebtSettlement.ID) async throws {
    try await database.write { db in
      try DebtSettlement.find(id).delete().execute(db)
      guard db.changesCount > 0 else { throw RepositoryError.notFound }
    }
  }
}

/// Keeps connections valid (R-DEBT-27).
public enum DebtSettlements {
  /// Deletes every broken connection as a whole; its other transactions are open again. Called at
  /// the **end** of each write that deletes or changes transactions, moves them between accounts or
  /// unlinks a debt account: a state in the middle of such a write may look broken. Costs one count
  /// while there is no connection.
  public static func repair(_ db: Database) throws {
    guard try DebtSettlement.fetchCount(db) > 0 else { return }
    let broken = Array(Calc.brokenDebtSettlements(try SQLiteDebtRepository.book(db)))
    guard !broken.isEmpty else { return }
    try DebtSettlement.where { $0.id.in(broken) }.delete().execute(db)
  }
}
