import AbacusDomain

/// The texts of one line of the Transactions account filter (D75). The line shows no currency
/// code (the tile has the symbol), so the tooltip and the VoiceOver label carry it: two accounts
/// may share a name and differ only by currency.
public enum AccountFilterText {
  /// "91 tx": how many transactions on the account match the other filters. Not an amount.
  public static func count(_ count: Int) -> String { "\(count.formatted()) tx" }

  /// "Cash · PLN".
  public static func tooltip(_ account: Account) -> String {
    "\(account.name) · \(account.currency.rawValue)"
  }

  /// "Cash, PLN, 91 transactions"; `count` is nil while the counts are not loaded.
  public static func accessibilityLabel(
    _ account: Account, count: Int?, isImpossible: Bool
  ) -> String {
    var parts = [account.name, account.currency.rawValue]
    if account.isArchived { parts.append("archived") }
    if isImpossible {
      parts.append("no rows")
    } else if let count {
      parts.append(count == 1 ? "1 transaction" : "\(count.formatted()) transactions")
    }
    return parts.joined(separator: ", ")
  }
}
