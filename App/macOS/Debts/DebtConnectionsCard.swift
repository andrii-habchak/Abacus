import AbacusDomain
import AbacusFeatures
import SwiftUI

/// The person's connections (R-DEBT-23): what was lent, what came back for it and how much each
/// connection closes, with Edit… and Disconnect.
struct DebtConnectionsCard: View {
  let model: DebtsModel
  let header: DebtsModel.Header
  let rows: [DebtsModel.ConnectionRow]
  @State private var disconnecting: DebtsModel.ConnectionRow?

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text("Connections").font(.headline)
      ForEach(rows) { row in
        connection(row)
      }
    }
    .padding(16)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(ManagePalette.inspectorBackground, in: .rect(cornerRadius: 12))
    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(ManagePalette.border))
    .confirmationDialog(
      "Disconnect these transactions?",
      isPresented: Binding(get: { disconnecting != nil }, set: { if !$0 { disconnecting = nil } }),
      titleVisibility: .visible, presenting: disconnecting
    ) { row in
      Button("Disconnect", role: .destructive) { Task { await model.disconnect(row.id) } }
      Button("Cancel", role: .cancel) {}
    } message: { row in
      Text(model.disconnectMessage(row.id))
    }
  }

  private func connection(_ row: DebtsModel.ConnectionRow) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(alignment: .top, spacing: 14) {
        side(row.loansTitle, row.loans)
        Image(systemName: "arrow.right")
          .foregroundStyle(.secondary)
          .padding(.top, 20)
          .accessibilityHidden(true)
        side(row.paybacksTitle, row.paybacks)
      }
      HStack(spacing: 8) {
        if !row.note.isEmpty {
          Text(row.note).font(.caption).foregroundStyle(.secondary).lineLimit(2)
        }
        Spacer(minLength: 0)
        Button("Edit…") { model.beginConnect(header.debtID, editing: row.id) }
          .disabled(header.isSettled)
          .help(header.isSettled ? "Reopen the debt to change its connections" : "Change what is connected")
        Button("Disconnect…") { disconnecting = row }
          .help("The amounts open again; the transactions stay")
      }
      .controlSize(.small)
    }
    .padding(12)
    .background(ManagePalette.card, in: .rect(cornerRadius: 8))
    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(ManagePalette.border))
  }

  private func side(_ title: String, _ items: [DebtsModel.ConnectionItem]) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(title).font(.caption).foregroundStyle(.secondary)
      ForEach(items) { item in
        HStack(alignment: .top, spacing: 8) {
          VStack(alignment: .leading, spacing: 1) {
            Text(item.title).font(.callout.weight(.medium)).lineLimit(1)
            Text(item.detail).font(.caption).foregroundStyle(.secondary).lineLimit(1).help(item.detail)
          }
          Spacer(minLength: 4)
          VStack(alignment: .trailing, spacing: 1) {
            Text(item.amountText).font(.callout.weight(.semibold).monospacedDigit())
            if let total = item.totalText {
              Text(total).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
          }
          .fixedSize()
        }
        .accessibilityElement(children: .combine)
      }
    }
    .frame(maxWidth: .infinity, alignment: .topLeading)
    .accessibilityElement(children: .contain)
    .accessibilityLabel(title)
  }
}
