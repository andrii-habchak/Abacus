import Foundation

// Salary paid through a payroll platform (R-TX-8). The bank statement shows only the payout, net of
// the platform's transfer fee: "Add Deel transaction" books the whole salary on the platform account
// and turns the bank row into a transfer platform → bank, linked by `Txn.payoutOfID`.

/// Reads and creates payouts (R-TX-8).
public protocol PayoutRepository: Sendable {
  /// The connection of a transaction, and what "Add Deel transaction" would start with when the
  /// transaction qualifies for it.
  func payoutInfo(for id: Txn.ID) async throws -> PayoutInfo
  /// Creates the salary on the platform account and converts the bank row in place, in one database
  /// transaction; remembers the account and the fee category. Throws `PayoutError`.
  @discardableResult
  func createPayout(_ request: PayoutRequest) async throws -> PayoutResult
}

public struct PayoutInfo: Hashable, Sendable {
  public var link: PayoutLink?
  /// Nil when the button is not offered (not a salary, on the platform account, linked already…).
  public var offer: PayoutOffer?

  public init(link: PayoutLink? = nil, offer: PayoutOffer? = nil) {
    self.link = link
    self.offer = offer
  }
}

/// The other transaction of a salary/payout pair.
public struct PayoutLink: Hashable, Sendable {
  public enum Role: Hashable, Sendable {
    /// The transaction asked about is the salary; the other one is its transfer.
    case paidOutBy
    /// The transaction asked about is the transfer; the other one is the salary.
    case payoutOf
  }

  public var role: Role
  public var txnID: Txn.ID
  /// The salary's platform account, or the bank account the transfer went to.
  public var accountName: String
  public var occurredAt: Date
  public var amountMinor: Int64
  public var currency: Currency

  public init(
    role: Role, txnID: Txn.ID, accountName: String, occurredAt: Date, amountMinor: Int64, currency: Currency
  ) {
    self.role = role
    self.txnID = txnID
    self.accountName = accountName
    self.occurredAt = occurredAt
    self.amountMinor = amountMinor
    self.currency = currency
  }
}

public struct PayoutOffer: Hashable, Sendable {
  /// The stored income as read; `PayoutRequest.income` carries it back.
  public var income: Txn
  public var currency: Currency
  /// Own accounts in the income's currency that can be the platform account, by name.
  public var accounts: [Account]
  /// The remembered platform account, else one named like the platform; nil: ask.
  public var accountID: Account.ID?
  /// The remembered fee category, else a bank-fees one; nil: ask.
  public var feeCategoryID: Category.ID?
  /// Why the income cannot be converted as it is now; the button explains instead of opening.
  public var refusal: PayoutError?

  public init(
    income: Txn, currency: Currency, accounts: [Account], accountID: Account.ID? = nil,
    feeCategoryID: Category.ID? = nil, refusal: PayoutError? = nil
  ) {
    self.income = income
    self.currency = currency
    self.accounts = accounts
    self.accountID = accountID
    self.feeCategoryID = feeCategoryID
    self.refusal = refusal
  }
}

public enum PayoutAccount: Hashable, Sendable {
  case existing(Account.ID)
  /// Created with the payout, in the income's currency.
  case new(name: String)
}

public struct PayoutRequest: Hashable, Sendable {
  /// The income as it was read; the row stored now must still equal it (`PayoutError.changed`).
  public var income: Txn
  public var account: PayoutAccount
  /// 0 or more, in the income's currency. 0 creates no fee record.
  public var feeMinor: Int64
  /// Required with a fee.
  public var feeCategoryID: Category.ID?
  /// Date of the new salary; the transfer keeps the bank row's date.
  public var occurredAt: Date

  public init(
    income: Txn, account: PayoutAccount, feeMinor: Int64, feeCategoryID: Category.ID?, occurredAt: Date
  ) {
    self.income = income
    self.account = account
    self.feeMinor = feeMinor
    self.feeCategoryID = feeCategoryID
    self.occurredAt = occurredAt
  }
}

public struct PayoutResult: Hashable, Sendable {
  /// The new income on the platform account.
  public var incomeID: Txn.ID
  /// The converted bank row (its id is unchanged).
  public var transferID: Txn.ID
  public var accountID: Account.ID

  public init(incomeID: Txn.ID, transferID: Txn.ID, accountID: Account.ID) {
    self.incomeID = incomeID
    self.transferID = transferID
    self.accountID = accountID
  }
}

public enum PayoutError: Error, Hashable, Sendable {
  case notFound
  /// The row is no longer the one the window was opened for.
  case changed
  /// Not a plain income of an own account, or part of a payout already.
  case notEligible
  /// Its fees or split lines would move to the platform account.
  case attachedRecords
  /// The settled bank row could no longer find its hold.
  case pendingAtBank
  /// Received in another currency than the account's: the fee and the platform account would need it too.
  case foreignCurrency
  case invalidAccount
  case invalidFee
  case feeCategoryRequired

  public var message: String {
    switch self {
    case .notFound: "This transaction no longer exists."
    case .changed: "This transaction was changed meanwhile. Close it and open it again."
    case .notEligible: "Only a salary received on your own account can be connected."
    case .attachedRecords:
      "This salary has fees or split lines. They would move to the payroll account. Remove them and save first."
    case .pendingAtBank: "The bank has not booked this payment yet. Try again once it is booked."
    case .foreignCurrency: "This salary was paid in another currency than its account. Only the same currency is supported."
    case .invalidAccount: "Choose another account in the same currency."
    case .invalidFee: "Enter a fee of 0 or more."
    case .feeCategoryRequired: "Choose a category for the fee."
    }
  }
}

/// Names the feature goes by (R-TX-8). Categories and accounts carry no built-in marker, so they are
/// recognised by name, whatever the case or accents; a renamed Salary category is not recognised.
public enum PayoutRules {
  public static let platformName = "Deel"
  public static let defaultFee = 25
  static let salaryName = "salary"
  /// Best first.
  static let feeNames = [
    "bank fees", "bank fee", "bank charges", "bank commission", "transfer fees", "transfer fee", "fees", "fee",
    "commission", "commissions",
  ]

  static func fold(_ text: String) -> String {
    TextFolding.fold(text.trimmingCharacters(in: .whitespacesAndNewlines))
  }

  /// Salary, or a subcategory of it.
  public static func isSalary(_ id: Category.ID?, in categories: [Category]) -> Bool {
    guard let own = categories.first(where: { $0.id == id }), own.kind == .income else { return false }
    let parent = categories.first { $0.id == own.parentID }
    return [own, parent].contains { $0.map { fold($0.name) == salaryName } ?? false }
  }

  public static func isPlatform(_ account: Account) -> Bool {
    fold(account.name).contains(fold(platformName))
  }

  /// An active expense category for bank fees.
  public static func feeCategory(in categories: [Category]) -> Category.ID? {
    let usable = categories.filter { $0.kind == .expense && !$0.isArchived }
    return feeNames.lazy.compactMap { name in usable.first { fold($0.name) == name }?.id }.first
  }
}
