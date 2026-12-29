import AbacusDomain
import AbacusFeatures
import SwiftUI

/// "Connect payback" (R-DEBT-23…27, D77, docs/design/N11-connect-payback.md): loans on the left,
/// paybacks on the right, how the ticked sides compare, what happens to a difference, and the
/// person's debt afterwards.
struct ConnectPaybackSheet: View {
  @Bindable var model: DebtConnectionModel
  var onCancel: () -> Void

  var body: some View {
    VStack(spacing: 0) {
      header.background(EditorPalette.header)
      EditorRule()
      content
      EditorRule()
      footer.background(EditorPalette.header)
    }
    .frame(width: 780)
    .background(EditorPalette.body)
    .font(.system(size: 13))
    .task { if model.phase == .idle { await model.load() } }
  }

  private var header: some View {
    HStack(alignment: .firstTextBaseline, spacing: 12) {
      Text(model.editing == nil ? "Connect payback" : "Edit connection").font(.system(size: 15, weight: .semibold))
      Spacer(minLength: 0)
      Text(model.personName).foregroundStyle(.secondary).lineLimit(1)
    }
    .padding(.horizontal, 20)
    .padding(.vertical, 14)
  }

  @ViewBuilder private var content: some View {
    switch model.phase {
    case .idle, .loading:
      ProgressView().frame(maxWidth: .infinity).frame(height: 420)
    case .failed(let message):
      Text(message).foregroundStyle(.secondary).padding(20).frame(maxWidth: .infinity).frame(height: 420)
    case .loaded:
      VStack(alignment: .leading, spacing: 14) {
        HStack(alignment: .top, spacing: 14) {
          column(model.perspective.loansTitle, rows: model.loans, empty: "Nothing open here") {
            if model.canSuggestLoans {
              Button("Suggest loans") { model.suggestLoans() }
                .help("Ticks the open loans that come closest to the ticked paybacks")
            }
          }
          column(model.perspective.paybacksTitle, rows: model.paybacks, empty: "Nothing open here") {
            if model.canSwitchPerspective {
              Button("Swap sides", systemImage: "arrow.left.arrow.right") { model.switchPerspective() }
                .help(
                  model.perspective == .iLent
                    ? "You borrowed from \(model.personName) and paid back" : "You lent to \(model.personName) and they paid back")
            }
          }
        }
        result
        TextField("Note (optional)", text: $model.note)
          .textFieldStyle(.roundedBorder)
      }
      .padding(.horizontal, 20)
      .padding(.vertical, 14)
    }
  }

  private func column<Actions: View>(
    _ title: String, rows: [DebtConnectionModel.Row], empty: String, @ViewBuilder actions: () -> Actions
  ) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 8) {
        Text(title).fontWeight(.semibold).foregroundStyle(EditorPalette.label)
        Spacer(minLength: 0)
        actions().controlSize(.small)
      }
      .frame(height: 20)
      ScrollView {
        LazyVStack(spacing: 0) {
          if rows.isEmpty {
            Text(empty).foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.vertical, 24)
          }
          ForEach(rows) { row in
            ConnectPaybackRow(row: row) { model.toggle(row.id) }
            if row.id != rows.last?.id { EditorRule() }
          }
        }
      }
      .frame(height: 232)
      .background(EditorPalette.lineBackground, in: .rect(cornerRadius: 8))
      .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(EditorPalette.rule))
    }
    .frame(maxWidth: .infinity)
    .accessibilityElement(children: .contain)
    .accessibilityLabel(title)
  }

  // MARK: Difference and result

  /// Room for every line from the start, so ticking a row does not resize the window.
  private var result: some View {
    VStack(alignment: .leading, spacing: 10) {
      if let comparison = model.comparison {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
          Text(comparison.text).monospacedDigit().lineLimit(2).fixedSize(horizontal: false, vertical: true)
          Spacer(minLength: 0)
          if let verdict = comparison.verdictText {
            Text(verdict).fontWeight(.semibold).monospacedDigit().fixedSize()
              .foregroundStyle(comparison.verdict == .even ? TxnPalette.inflow : TxnPalette.badge(.pending).text)
          }
        }
        .accessibilityElement(children: .combine)
      } else {
        Text("The two sides are compared here.").foregroundStyle(.secondary)
      }
      if let missing = model.missingRateText {
        Text(missing).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      }
      if !model.offeredModes.isEmpty {
        HStack(alignment: .top, spacing: 24) {
          ForEach(model.offeredModes, id: \.self) { mode in
            ConnectPaybackChoice(title: mode.title, detail: model.detail(of: mode), isOn: model.mode == mode) {
              model.mode = mode
            }
          }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("What happens to the difference")
      }
      Spacer(minLength: 0)
      EditorRule()
      HStack(alignment: .firstTextBaseline, spacing: 12) {
        Text("\(model.personName)'s debt after connecting").foregroundStyle(EditorPalette.label)
        Spacer(minLength: 0)
        outcome
      }
      .accessibilityElement(children: .combine)
    }
    .padding(12)
    .frame(minHeight: 148, alignment: .top)
    .background(EditorPalette.summary, in: .rect(cornerRadius: 8))
  }

  @ViewBuilder private var outcome: some View {
    switch model.outcome {
    case .incomplete:
      Text("—").foregroundStyle(.secondary).accessibilityLabel("Not known yet")
    case .undecided:
      Text("Depends on your choice").foregroundStyle(.secondary)
    case .settledUp:
      Text("Settled up").fontWeight(.semibold).foregroundStyle(TxnPalette.inflow)
    case .open(let balances):
      HStack(spacing: 14) {
        ForEach(balances) { balance in
          HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(balance.text).fontWeight(.semibold).monospacedDigit()
              .foregroundStyle(balance.tone == .lent ? DebtStyle.lent : DebtStyle.borrowed)
            Text(balance.label).font(.system(size: 11)).foregroundStyle(.secondary)
          }
        }
      }
      .fixedSize()
    }
  }

  private var footer: some View {
    HStack(spacing: 8) {
      if let error = model.errorMessage {
        Text(error)
          .font(.system(size: 12))
          .foregroundStyle(EditorPalette.error)
          .fixedSize(horizontal: false, vertical: true)
      } else if let hint = model.hint {
        Text(hint).font(.system(size: 12)).foregroundStyle(.secondary)
      }
      Spacer(minLength: 8)
      Button("Cancel", action: onCancel)
        .keyboardShortcut(.cancelAction)
      Button(model.editing == nil ? "Connect" : "Save") { Task { await model.save() } }
        .keyboardShortcut(.defaultAction)
        .buttonStyle(.borderedProminent)
        .disabled(!model.canSave)
        .help(model.hint ?? "")
    }
    .controlSize(.large)
    .padding(.horizontal, 20)
    .padding(.vertical, 12)
  }
}

/// A transaction that can be ticked; the whole row is the target.
private struct ConnectPaybackRow: View {
  let row: DebtConnectionModel.Row
  var onToggle: () -> Void

  var body: some View {
    Button(action: onToggle) {
      HStack(alignment: .top, spacing: 8) {
        Image(systemName: row.isSelected ? "checkmark.square.fill" : "square")
          .font(.system(size: 14))
          .foregroundStyle(row.isSelected ? Color.accentColor : Color.secondary)
        VStack(alignment: .leading, spacing: 3) {
          HStack(spacing: 6) {
            Text(row.title).fontWeight(.medium).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 6)
            DebtStatusPill(status: row.status)
            Text(row.openText).fontWeight(.semibold).monospacedDigit().fixedSize()
          }
          HStack(spacing: 6) {
            Text(row.detail).lineLimit(1).truncationMode(.tail).help(row.detail)
            Spacer(minLength: 6)
            if let note = row.restText ?? row.totalText { Text(note).monospacedDigit().fixedSize() }
          }
          .font(.system(size: 11))
          .foregroundStyle(.secondary)
        }
      }
      .padding(.horizontal, 10)
      .padding(.vertical, 8)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .background(row.isSelected ? TxnPalette.chipActiveBackground.opacity(0.6) : .clear)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(
      [row.title, row.detail, row.openText, row.restText ?? row.totalText, row.status.title].compactMap(\.self)
        .joined(separator: ", "))
    .accessibilityAddTraits(row.isSelected ? [.isToggle, .isSelected] : .isToggle)
    .accessibilityValue(row.isSelected ? "Ticked" : "Not ticked")
    .accessibilityAction(.default, onToggle)
  }
}

/// One of the two answers; none is on until the user picks (R-DEBT-25).
private struct ConnectPaybackChoice: View {
  let title: String
  let detail: String
  let isOn: Bool
  var onPick: () -> Void

  var body: some View {
    Button(action: onPick) {
      HStack(alignment: .firstTextBaseline, spacing: 7) {
        Image(systemName: isOn ? "circle.inset.filled" : "circle")
          .foregroundStyle(isOn ? Color.accentColor : Color.secondary)
        VStack(alignment: .leading, spacing: 2) {
          Text(title).fontWeight(.medium)
          Text(detail).font(.system(size: 11)).foregroundStyle(.secondary).monospacedDigit()
            .fixedSize(horizontal: false, vertical: true)
        }
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("\(title). \(detail)")
    .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
    .accessibilityAction(.default, onPick)
  }
}

/// Open / Partly paid back / Paid back, in the colours of the transaction list's badges.
struct DebtStatusPill: View {
  let status: DebtPaybackStatus

  var body: some View { TransactionBadge(badge: .init(status)) }
}

extension View {
  /// The window over the Debts tab, the dashboard or the Transactions list. A plain sheet of the
  /// main window, so the app lock hides it like the others (R-LOCK-11).
  func connectPaybackSheet(_ model: DebtConnectionModel?, close: @escaping () -> Void) -> some View {
    sheet(isPresented: Binding(get: { model != nil }, set: { if !$0 { close() } })) {
      if let model { ConnectPaybackSheet(model: model, onCancel: close) }
    }
  }
}
