import AbacusDomain
import AbacusFeatures
import SwiftUI

/// The currency tile of an account (Accounts page; the Transactions account filter, D75): the
/// symbol on the account's colour (R-MGMT-7) or, without one, blue for assets and red for
/// liabilities; dimmed when archived. Decorative: whoever shows it says the currency in text.
struct AccountTile: View {
  let symbol: String
  let colorHex: String?
  let isLiability: Bool
  let isArchived: Bool
  /// Side length; 30 on the Accounts page.
  var size: CGFloat = 30

  var body: some View {
    Text(symbol)
      .font(.system(size: max(size * 0.4, 10), weight: .semibold))
      .foregroundStyle(.white)
      .frame(width: size, height: size)
      .background(color, in: .rect(cornerRadius: size * 8 / 30))
      .opacity(isArchived ? 0.45 : 1)
      .accessibilityHidden(true)
  }

  private var color: Color {
    if ColorPalette.rgb(colorHex) != nil { return ManagePalette.hex(colorHex) }
    return isLiability ? ManagePalette.liability : ManagePalette.asset
  }
}

extension AccountTile {
  init(_ account: Account, size: CGFloat) {
    self.init(
      symbol: ManageText.symbol(account.currency), colorHex: account.colorHex,
      isLiability: account.kind.isLiability, isArchived: account.isArchived, size: size)
  }
}
