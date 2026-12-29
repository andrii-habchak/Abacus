import AbacusDomain
import Foundation
import SQLiteData

/// Accounts (R-ACC). Archive instead of delete when the account has history.
public struct SQLiteAccountRepository: AccountRepository {
  public let database: any DatabaseWriter
  public let calendar: Calendar

  public init(database: any DatabaseWriter, calendar: Calendar = .current) {
    self.database = database
    self.calendar = calendar
  }

  public func accounts(includeArchived: Bool) async throws -> [Account] {
    try await database.read { db in
      try Account
        .where { if !includeArchived { !$0.isArchived } }
        .order { ($0.position, $0.name) }
        .fetchAll(db)
    }
  }

  /// Inserts or updates. The currency cannot change once the account has transactions (R-ACC-1).
  public func save(_ account: Account) async throws {
    try await database.write { db in
      if let existing = try Account.find(account.id).fetchOne(db),
        existing.currency != account.currency,
        // N5 (R-REC-5): scheduled items on the account fix its currency too.
        try Self.hasTransactions(account.id, db) || ScheduledRules.hasItems(onAccount: account.id, db)
      {
        throw StoreError.currencyLocked
      }
      try Account.upsert { Account.Draft(account) }.execute(db)
      // R-MGMT-7: an account saved without a colour gets one apart from the other accounts'.
      if ColorPalette.rgb(account.colorHex) == nil { try ColorFill.fillAccounts(db) }
    }
  }

  /// R-ACC-4: archived accounts keep their history; callers confirm a non-zero balance first.
  public func setArchived(_ id: Account.ID, _ isArchived: Bool) async throws {
    let calendar = self.calendar
    let now = Date()
    try await database.write { db in
      try Account.find(id).update { $0.isArchived = isArchived }.execute(db)
      guard db.changesCount > 0 else { throw RepositoryError.notFound }
      // N5 (R-REC-5): its scheduled items pause ("Account archived") and resume with it.
      try ScheduledRules.accountArchived(id, isArchived, today: Day(now, calendar: calendar), now: now, calendar: calendar, db)
    }
  }

  /// R-ACC-5: only an account without transactions (either side of a transfer) can be deleted.
  /// Its categorisation rules go with it; remembered import mappings to it are forgotten.
  public func delete(_ id: Account.ID) async throws {
    try await database.write { db in
      guard try Account.find(id).fetchCount(db) > 0 else { throw RepositoryError.notFound }
      if try Self.hasTransactions(id, db) { throw RepositoryError.accountHasTransactions }
      try ImportMapping
        .where { $0.kind.eq(MappingKind.account) && $0.targetID.eq(id) }
        .delete().execute(db)
      // N5 (R-REC-5): its scheduled items go too (their resolved history stays).
      try ScheduledRules.accountDeleted(id, db)
      try Account.find(id).delete().execute(db)
      try DebtSettlements.repair(db)
    }
  }

  // MARK: Groups (R-MGMT-9, D48)

  public func groups() async throws -> [AccountGroup] {
    try await database.read { db in
      try AccountGroup.order { ($0.position, $0.name) }.fetchAll(db)
    }
  }

  public func saveGroup(_ group: AccountGroup) async throws {
    try await database.write { db in
      try AccountGroup.upsert { AccountGroup.Draft(group) }.execute(db)
    }
  }

  /// Its accounts move to the top level (explicitly, and by `ON DELETE SET NULL`).
  public func deleteGroup(_ id: AccountGroup.ID) async throws {
    try await database.write { db in
      guard try AccountGroup.find(id).fetchCount(db) > 0 else { throw RepositoryError.notFound }
      try Account.where { $0.groupID.eq(id) }.update { $0.groupID = #bind(nil) }.execute(db)
      try AccountGroup.find(id).delete().execute(db)
    }
  }

  /// R-ACC-3: balance of every account at the end of `day` (opening balance + effects), in the
  /// account's currency.
  public func balances(asOf day: Day) async throws -> [Account.ID: Int64] {
    let series = try await SQLiteReportQueries(database: database, calendar: calendar)
      .balances(on: [day], includeArchived: true)
    return series.balances.mapValues { $0.first ?? 0 }
  }

  static func hasTransactions(_ id: Account.ID, _ db: Database) throws -> Bool {
    try Txn.where { $0.accountID.eq(id) || $0.toAccountID.eq(id) }.fetchCount(db) > 0
  }
}
