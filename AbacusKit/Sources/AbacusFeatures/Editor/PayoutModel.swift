import AbacusDomain
import Foundation
import Observation

/// The "Add Deel transaction" window (R-TX-8): platform account, fee, fee category and date,
/// prefilled, with the lines of what Create will do.
@MainActor
@Observable
public final class PayoutModel: Identifiable {
  public struct AccountOption: Hashable, Identifiable, Sendable {
    public var account: PayoutAccount
    public var label: String
    public var id: PayoutAccount { account }
  }

  public let offer: PayoutOffer
  public let accountOptions: [AccountOption]
  public let categoryOptions: [EditorReference.CategoryOption]
  /// Nil: the user has to pick one.
  public var account: PayoutAccount?
  public var feeText: String
  public var feeCategoryID: AbacusDomain.Category.ID?
  public var occurredAt: Date
  public internal(set) var errorMessage: String?
  public internal(set) var isWorking = false

  @ObservationIgnored private let reference: EditorReference
  @ObservationIgnored private let moneyFormat = TransactionMoneyFormat()

  public init(offer: PayoutOffer, reference: EditorReference) {
    self.offer = offer
    self.reference = reference
    var options = offer.accounts.map {
      AccountOption(account: .existing($0.id), label: EditorReference.accountLabel($0))
    }
    let new = PayoutAccount.new(name: PayoutRules.platformName)
    if !offer.accounts.contains(where: PayoutRules.isPlatform) {
      options.append(
        AccountOption(account: new, label: "New account “\(PayoutRules.platformName)” · \(offer.currency.rawValue)"))
    }
    accountOptions = options
    account = offer.accountID.map(PayoutAccount.existing) ?? (offer.accounts.isEmpty ? new : nil)
    categoryOptions = reference.categoryOptions(kind: .expense, including: offer.feeCategoryID)
    feeText = String(PayoutRules.defaultFee)
    feeCategoryID = offer.feeCategoryID
    occurredAt = offer.income.occurredAt
  }

  public var currencyCode: String { offer.currency.rawValue }

  public var feeMinor: Int64? { EditorAmount.minor(feeText, code: currencyCode) }

  /// What is still missing, as `PayoutError` says it; nil when Create can run.
  public var issue: PayoutError? {
    if account == nil { return .invalidAccount }
    guard let feeMinor else { return .invalidFee }
    return feeMinor > 0 && feeCategoryID == nil ? .feeCategoryRequired : nil
  }

  public var canCreate: Bool { issue == nil && !isWorking }

  public var request: PayoutRequest? {
    guard issue == nil, let account, let feeMinor else { return nil }
    return PayoutRequest(
      income: offer.income, account: account, feeMinor: feeMinor, feeCategoryID: feeMinor > 0 ? feeCategoryID : nil,
      occurredAt: occurredAt)
  }

  /// "+$10,450.00 income on Deel (Salary)", "This transaction becomes a $10,425.00 transfer
  /// Deel → Firma USD", "−$25.00 fee on
  /// Deel (Fees)"; empty until the form is complete.
  public var previewLines: [String] {
    guard let request else { return [] }
    let platform = accountName(request.account)
    let bank = reference.account(offer.income.accountID)?.name ?? "the bank account"
    let net = offer.income.amountMinor
    var lines = [
      "\(money(net + request.feeMinor, .always)) income on \(platform)\(category(offer.income.categoryID))",
      "This transaction becomes a \(money(net, .none)) transfer \(platform) → \(bank)",
    ]
    if request.feeMinor > 0 {
      lines.append("\(money(-request.feeMinor, .always)) fee on \(platform)\(category(request.feeCategoryID))")
    }
    return lines
  }

  /// "The balance of Firma USD does not change."
  public var balanceNote: String {
    "The balance of \(reference.account(offer.income.accountID)?.name ?? "the bank account") does not change."
  }

  private func accountName(_ account: PayoutAccount) -> String {
    switch account {
    case .existing(let id): offer.accounts.first { $0.id == id }?.name ?? ""
    case .new(let name): name
    }
  }

  private func category(_ id: AbacusDomain.Category.ID?) -> String {
    reference.categoryPath(id).map { " (\($0))" } ?? ""
  }

  private func money(_ minor: Int64, _ sign: TransactionMoneyFormat.Sign) -> String {
    moneyFormat.string(minor: minor, code: currencyCode, sign: sign)
  }
}
