import AbacusDomain
import Foundation
import Testing

@testable import AbacusFeatures

@Suite("Account filter line texts (D75)")
struct AccountFilterTextTests {
  static func account(archived: Bool = false) -> Account {
    Account(name: "Cash", currency: .PLN, kind: .cash, openingDate: Date(timeIntervalSince1970: 0), isArchived: archived)
  }

  @Test func countIsMarkedAsTransactions() {
    #expect(AccountFilterText.count(1) == "1 tx")
    #expect(AccountFilterText.count(91) == "91 tx")
  }

  @Test func tooltipCarriesTheCurrency() {
    #expect(AccountFilterText.tooltip(Self.account()) == "Cash · PLN")
  }

  @Test func accessibilityLabelSaysNameCurrencyAndCount() {
    let account = Self.account()
    #expect(AccountFilterText.accessibilityLabel(account, count: 91, isImpossible: false) == "Cash, PLN, 91 transactions")
    #expect(AccountFilterText.accessibilityLabel(account, count: 1, isImpossible: false) == "Cash, PLN, 1 transaction")
    #expect(AccountFilterText.accessibilityLabel(account, count: nil, isImpossible: false) == "Cash, PLN")
    #expect(AccountFilterText.accessibilityLabel(account, count: 0, isImpossible: true) == "Cash, PLN, no rows")
    #expect(
      AccountFilterText.accessibilityLabel(Self.account(archived: true), count: 2, isImpossible: false)
        == "Cash, PLN, archived, 2 transactions")
  }
}
