import AbacusDomain
import Foundation
import SQLiteData

/// Salary paid through a payroll platform (R-TX-8): the bank row becomes the platform's payout and
/// the salary is booked on the platform account. `RefundLinks.repair` keeps the link valid.
public struct SQLitePayoutRepository: PayoutRepository {
  public let database: any DatabaseWriter
  public let calendar: Calendar
  let now: @Sendable () -> Date

  public init(
    database: any DatabaseWriter, calendar: Calendar = .current, now: @escaping @Sendable () -> Date = { Date() }
  ) {
    self.database = database
    self.calendar = calendar
    self.now = now
  }

  // MARK: Read

  public func payoutInfo(for id: Txn.ID) async throws -> PayoutInfo {
    try await database.read { db in
      guard let txn = try Txn.find(id).fetchOne(db) else { throw PayoutError.notFound }
      if let link = try Payouts.link(of: txn, db) { return PayoutInfo(link: link) }
      return PayoutInfo(offer: try Self.offer(for: txn, db))
    }
  }

  private static func offer(for txn: Txn, _ db: Database) throws -> PayoutOffer? {
    guard Payouts.isPlainIncome(txn), let account = try Account.find(txn.accountID).fetchOne(db),
      try Payouts.isOwn(account, db)
    else { return nil }
    let categories = try AbacusDomain.Category.order { ($0.position, $0.name) }.fetchAll(db)
    guard PayoutRules.isSalary(txn.categoryID, in: categories) else { return nil }
    let remembered = try rememberedID(.payoutAccountID, db)
    guard account.id != remembered, !PayoutRules.isPlatform(account) else { return nil }

    let accounts = try Account.where { !$0.isArchived }.order { ($0.name, $0.id) }.fetchAll(db)
      .filter { try $0.id != account.id && $0.currency == account.currency && Payouts.isOwn($0, db) }
    let platform = accounts.first { $0.id == remembered } ?? accounts.first(where: PayoutRules.isPlatform)
    let feeID = try rememberedID(.payoutFeeCategoryID, db)
    let fee = categories.first { $0.id == feeID && $0.kind == .expense && !$0.isArchived }?.id
    return PayoutOffer(
      income: txn, currency: account.currency, accounts: accounts, accountID: platform?.id,
      feeCategoryID: fee ?? PayoutRules.feeCategory(in: categories),
      refusal: try Payouts.refusal(for: txn, on: account, db))
  }

  private static func rememberedID(_ key: SettingKey, _ db: Database) throws -> UUID? {
    try SQLiteSettingsRepository.value(key, db).flatMap(UUID.init(uuidString:))
  }

  // MARK: Create

  @discardableResult
  public func createPayout(_ request: PayoutRequest) async throws -> PayoutResult {
    let calendar = self.calendar
    let now = now()
    return try await database.write { db in
      guard var transfer = try Txn.find(request.income.id).fetchOne(db) else { throw PayoutError.notFound }
      guard transfer == request.income else { throw PayoutError.changed }
      guard Payouts.isPlainIncome(transfer), try Payouts.link(of: transfer, db) == nil,
        let bank = try Account.find(transfer.accountID).fetchOne(db), try Payouts.isOwn(bank, db)
      else { throw PayoutError.notEligible }
      if let refusal = try Payouts.refusal(for: transfer, on: bank, db) { throw refusal }
      let (gross, overflow) = transfer.amountMinor.addingReportingOverflow(request.feeMinor)
      guard request.feeMinor >= 0, !overflow else { throw PayoutError.invalidFee }
      if request.feeMinor > 0 {
        guard let id = request.feeCategoryID, let category = try AbacusDomain.Category.find(id).fetchOne(db),
          category.kind == .expense
        else { throw PayoutError.feeCategoryRequired }
      }
      let platform = try Self.platformAccount(request, bank: bank, calendar: calendar, db)

      let income = Txn(
        type: .income, occurredAt: request.occurredAt, accountID: platform.id, amountMinor: gross,
        categoryID: transfer.categoryID, payee: transfer.payee, eventID: transfer.eventID, createdAt: now)
      try Txn.insert { income }.execute(db)

      // In place: the id, fingerprints, import batch, dates and note stay (R-IMP-3).
      transfer.type = .transfer
      transfer.accountID = platform.id
      transfer.toAccountID = bank.id
      transfer.toAmountMinor = transfer.amountMinor
      transfer.categoryID = nil
      transfer.originalAmountMinor = nil
      transfer.originalCurrencyCode = nil
      transfer.isToCleared = transfer.isCleared
      transfer.isCleared = false
      transfer.payoutOfID = income.id
      try Txn.upsert { Txn.Draft(transfer) }.execute(db)
      if request.feeMinor > 0 {
        let fee = AttachedRecord(
          txnID: transfer.id, kind: .expense, categoryID: request.feeCategoryID, amountMinor: request.feeMinor,
          note: "Transfer fee")
        try AttachedRecord.insert { fee }.execute(db)
      }
      // R-REC: the salary is what the scheduled item expects, not its payout.
      try Payouts.moveOccurrences(from: transfer.id, to: income, calendar: calendar, db)
      try RefundLinks.repair(db)

      try AppSetting.upsert { AppSetting(.payoutAccountID, value: platform.id.uuidString) }.execute(db)
      if request.feeMinor > 0, let category = request.feeCategoryID {
        try AppSetting.upsert { AppSetting(.payoutFeeCategoryID, value: category.uuidString) }.execute(db)
      }
      return PayoutResult(incomeID: income.id, transferID: transfer.id, accountID: platform.id)
    }
  }

  private static func platformAccount(
    _ request: PayoutRequest, bank: Account, calendar: Calendar, _ db: Database
  ) throws -> Account {
    switch request.account {
    case .existing(let id):
      guard let account = try Account.find(id).fetchOne(db), account.id != bank.id, !account.isArchived,
        account.currency == bank.currency, try Payouts.isOwn(account, db)
      else { throw PayoutError.invalidAccount }
      return account
    case .new(let name):
      let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !name.isEmpty else { throw PayoutError.invalidAccount }
      let last = try Account.fetchAll(db).map(\.position).max() ?? -1
      let account = Account(
        name: name, currency: bank.currency, kind: .bank,
        openingDate: calendar.startOfDay(for: min(request.occurredAt, request.income.occurredAt)), position: last + 1)
      try Account.insert { account }.execute(db)
      try ColorFill.fillAccounts(db)
      return account
    }
  }
}

extension SQLiteImportStore {
  /// Per batch, the salaries "Add Deel transaction" booked for its rows: undoing the batch removes
  /// them too (R-TX-8). Batches without one are left out.
  public func payoutSalaryCounts() async throws -> [ImportBatch.ID: Int] {
    try await database.read { db in
      let batches = try Txn.where { $0.payoutOfID.isNot(nil) && $0.importBatchID.isNot(nil) }.fetchAll(db)
        .compactMap(\.importBatchID)
      var counts: [ImportBatch.ID: Int] = [:]
      for id in Set(batches) {
        let count = try Payouts.incomes(ofBatch: id, db).count
        if count > 0 { counts[id] = count }
      }
      return counts
    }
  }
}

/// Rules shared by the repository and undo of an import.
enum Payouts {
  /// Money received: not a reversal, a balance correction or a debt leg.
  static func isPlainIncome(_ txn: Txn) -> Bool {
    txn.type == .income && !txn.isRefund && !txn.isBalanceCorrection && txn.debtRecordID == nil && txn.amountMinor > 0
  }

  /// Mine: neither a liability nor linked to a person's debt.
  static func isOwn(_ account: Account, _ db: Database) throws -> Bool {
    let id = account.id
    return try !account.kind.isLiability && DebtAccountLink.where { $0.accountID.eq(id) }.fetchCount(db) == 0
  }

  static func refusal(for txn: Txn, on account: Account, _ db: Database) throws -> PayoutError? {
    if txn.isPendingAtBank { return .pendingAtBank }
    if let code = txn.originalCurrencyCode, code.uppercased() != account.currency.rawValue { return .foreignCurrency }
    let id = txn.id
    if try AttachedRecord.where({ $0.txnID.eq(id) }).fetchCount(db) > 0 { return .attachedRecords }
    return nil
  }

  /// The other side; nil too when a link points at a row that is gone (a delete that skipped the repair).
  static func link(of txn: Txn, _ db: Database) throws -> PayoutLink? {
    let other: Txn?
    let role: PayoutLink.Role
    if let incomeID = txn.payoutOfID {
      role = .payoutOf
      other = try Txn.find(incomeID).fetchOne(db)
    } else {
      let id = txn.id
      role = .paidOutBy
      other = try Txn.where { $0.payoutOfID.eq(id) }.order { ($0.occurredAt, $0.id) }.fetchAll(db).first
    }
    guard let other, let own = try Account.find(other.accountID).fetchOne(db) else { return nil }
    let shown = try role == .paidOutBy ? other.toAccountID.flatMap { try Account.find($0).fetchOne(db) } : own
    return PayoutLink(
      role: role, txnID: other.id, accountName: shown?.name ?? own.name, occurredAt: other.occurredAt,
      amountMinor: other.amountMinor, currency: own.currency)
  }

  /// Occurrences `id` paid are paid by `txn` instead, with its day and amount.
  static func moveOccurrences(from id: Txn.ID, to txn: Txn, calendar: Calendar, _ db: Database) throws {
    for var row in try ScheduledOccurrence.where({ $0.txnID.eq(id) }).fetchAll(db) {
      row.txnID = txn.id
      row.actualDay = Day(txn.occurredAt, calendar: calendar).string
      row.actualAmountMinor = txn.amountMinor
      try ScheduledOccurrence.upsert { ScheduledOccurrence.Draft(row) }.execute(db)
    }
  }

  // MARK: Undo of an import (R-IMP-6)

  /// The salaries booked for payouts among the batch's own transactions. They restate rows the undo
  /// deletes, so they go with them.
  static func incomes(ofBatch batchID: ImportBatch.ID, _ db: Database) throws -> [Txn.ID] {
    let ids = try Txn.where { $0.importBatchID.eq(batchID) && $0.payoutOfID.isNot(nil) }.fetchAll(db).compactMap(\.payoutOfID)
    return try Txn.where { $0.id.in(ids) && $0.importBatchID.is(nil) }.select(\.id).fetchAll(db)
  }

  /// Turns a payout back into the income it was made from and deletes the salary and the fee.
  static func revert(_ payout: Txn, calendar: Calendar, _ db: Database) throws {
    guard let incomeID = payout.payoutOfID, let bank = payout.toAccountID else { return }
    var txn = payout
    txn.type = .income
    txn.accountID = bank
    txn.amountMinor = payout.toAmountMinor ?? payout.amountMinor
    txn.toAccountID = nil
    txn.toAmountMinor = nil
    txn.categoryID = try Txn.find(incomeID).fetchOne(db)?.categoryID
    txn.isCleared = payout.isToCleared
    txn.isToCleared = false
    txn.isEstimatedTransferAmount = false
    txn.payoutOfID = nil
    try Txn.upsert { Txn.Draft(txn) }.execute(db)
    let id = txn.id
    try AttachedRecord.where { $0.txnID.eq(id) }.delete().execute(db)
    try moveOccurrences(from: incomeID, to: txn, calendar: calendar, db)
    try Txn.find(incomeID).delete().execute(db)
  }
}
