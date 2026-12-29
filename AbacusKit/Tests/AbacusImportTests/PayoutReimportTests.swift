import AbacusDomain
import AbacusStore
import Foundation
import Testing

@testable import AbacusImport

/// R-TX-8, R-IMP-3 (N10): the bank's row is recognised after it became a payout. Synthetic data only.
@Suite("Re-import after a payout (N10)")
struct PayoutReimportTests {
  typealias F = PipelineFixture
  typealias Env = PipelineIntegrationTests.Env

  static let deel = Account(id: F.id(3), name: "Deel", currency: .USD, kind: .bank, openingDate: F.date("2026-01-01", 0))
  static let fees = AbacusDomain.Category(id: F.id(12), name: "Fees", kind: .expense)

  private func incoming(_ day: String, _ amount: String, balance: String, _ title: String) -> String {
    #""\#(day)","\#(day)","Przelew na konto","+\#(amount)","USD","+\#(balance)","Rachunek nadawcy: 11 1111 1111 1111 1111 1111 1111","Nazwa nadawcy: PAYROLL EXAMPLE","Tytuł: \#(title)","","","""#
  }

  @Test("R-TX-8, R-IMP-3: the same file and an overlapping statement do not create the salary again")
  func reimport() async throws {
    let env = try Env()
    try await env.accounts.save(F.pkoUSD)
    try await env.accounts.save(Self.deel)
    let categories = SQLiteCategoryRepository(database: env.database)
    try await categories.save(F.salary)
    try await categories.save(Self.fees)
    let march = incoming("2026-03-05", "5000.00", balance: "5000.00", "SALARY MARCH")
    let april = incoming("2026-04-05", "5000.00", balance: "10000.00", "SALARY APRIL")
    let (_, summary) = try await env.importFile(F.pko([march]), "march.csv", into: F.pkoUSD.id)
    #expect(summary.created == 1)

    var row = try #require(try await env.allTxns().first)
    row.txn.categoryID = F.salary.id
    try await env.txns.save(row.txn, lines: [])
    let payouts = SQLitePayoutRepository(database: env.database, calendar: env.calendar)
    let offer = try #require(try await payouts.payoutInfo(for: row.txn.id).offer)
    try await payouts.createPayout(
      PayoutRequest(
        income: offer.income, account: .existing(Self.deel.id), feeMinor: 25_00, feeCategoryID: Self.fees.id,
        occurredAt: offer.income.occurredAt))
    let after = try await env.allTxns()
    #expect(after.count == 2)

    let (same, sameSummary) = try await env.importFile(F.pko([march]), "march.csv", into: F.pkoUSD.id)
    #expect(same.counts.alreadyImported == 1 && sameSummary.created == 0)
    #expect(try await Set(env.allTxns()) == Set(after))

    let (overlap, overlapSummary) = try await env.importFile(F.pko([april, march]), "april.csv", into: F.pkoUSD.id)
    #expect(overlap.counts.alreadyImported == 1 && overlapSummary.created == 1)
    let all = try await env.allTxns()
    #expect(all.count == 3 && Set(after).isSubset(of: Set(all)))
    #expect(try await env.balances()[F.pkoUSD.id] == 10_000_00)
    #expect(try await env.balances()[Self.deel.id] == 0)
  }
}
