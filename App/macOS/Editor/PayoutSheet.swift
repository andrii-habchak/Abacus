import AbacusDomain
import AbacusFeatures
import SwiftUI

/// "Add Deel transaction" (R-TX-8): a short prefilled window over the editor of a salary.
struct PayoutSheet: View {
  @Bindable var model: PayoutModel
  var onCreate: () -> Void
  var onCancel: () -> Void

  var body: some View {
    VStack(spacing: 0) {
      VStack(alignment: .leading, spacing: 3) {
        Text("Add Deel transaction").font(.system(size: 15, weight: .semibold))
        Text("Books the full salary on your payroll account, before the transfer fee.")
          .font(.system(size: 12))
          .foregroundStyle(.secondary)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 20)
      .padding(.vertical, 14)
      .background(EditorPalette.header)
      EditorRule()
      VStack(alignment: .leading, spacing: 14) {
        form
        preview
      }
      .padding(.horizontal, 20)
      .padding(.vertical, 14)
      EditorRule()
      footer
        .background(EditorPalette.header)
    }
    .frame(width: 480)
    .background(EditorPalette.body)
    .font(.system(size: 13))
  }

  private var form: some View {
    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
      GridRow {
        EditorLabel("Payroll account")
        Picker("Payroll account", selection: $model.account) {
          if model.account == nil { Text("Choose an account").tag(PayoutAccount?.none) }
          ForEach(model.accountOptions) { Text($0.label).tag(Optional($0.account)) }
        }
        .labelsHidden()
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      GridRow {
        EditorLabel("Transfer fee")
        HStack(spacing: 8) {
          EditorAmountField(title: "Transfer fee", text: $model.feeText, width: 90)
          Text(model.currencyCode).foregroundStyle(.secondary)
        }
      }
      GridRow {
        EditorLabel("Fee category")
        CategoryPicker(
          items: model.categoryOptions.map { $0.pickerItem() }, selection: $model.feeCategoryID,
          placeholder: "Choose a category", width: .infinity)
      }
      GridRow {
        EditorLabel("Salary date")
        DatePicker("Salary date", selection: $model.occurredAt, displayedComponents: .date)
          .labelsHidden()
          .datePickerStyle(.field)
      }
    }
  }

  private var preview: some View {
    VStack(alignment: .leading, spacing: 4) {
      if let issue = model.issue {
        Text(issue.message).foregroundStyle(.secondary)
      } else {
        Text("What Create does").fontWeight(.semibold).foregroundStyle(EditorPalette.label)
        ForEach(model.previewLines, id: \.self) { Text($0).monospacedDigit() }
        Text(model.balanceNote).foregroundStyle(.secondary)
      }
    }
    .font(.system(size: 12))
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(10)
    .background(RoundedRectangle(cornerRadius: 8).fill(EditorPalette.summary))
  }

  private var footer: some View {
    HStack(spacing: 8) {
      if let error = model.errorMessage {
        Text(error)
          .font(.system(size: 11))
          .foregroundStyle(EditorPalette.error)
          .fixedSize(horizontal: false, vertical: true)
      }
      Spacer(minLength: 8)
      Button("Cancel", action: onCancel)
        .keyboardShortcut(.cancelAction)
      Button("Create", action: onCreate)
        .keyboardShortcut(.defaultAction)
        .buttonStyle(.borderedProminent)
        .disabled(!model.canCreate)
    }
    .controlSize(.large)
    .padding(.horizontal, 20)
    .padding(.vertical, 12)
  }
}
