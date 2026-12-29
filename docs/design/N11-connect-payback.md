# N11 — Connect payback (approved, D77)

A sheet over the main window. `R-DEBT-23`…`R-DEBT-27`. All data in the pictures is synthetic.

| Part | Content |
|---|---|
| Header | "Connect payback" ("Edit connection" when editing), the person at the right |
| Two columns | "You lent" / "Paid back", or "You borrowed" / "You paid back". "Swap sides" shows only when both readings are possible. Long lists scroll |
| Row | Checkbox, title, date and account, status pill, open amount. The pill shows the status after connecting |
| Comparison | "2,000.00 PLN lent · 430.00 EUR back = 1,849.00 PLN at 4.30", at the right "151.00 PLN short", "… over" or "Even" |
| Choice | "Fully paid back" or "Keep the rest open". Not preset, cleared when the ticks change, hidden when even. Without a rate only "Fully paid back", with the reason |
| Result | "<person>'s debt after connecting": "Settled up" or the open amount per currency |
| Footer | What is still missing, Cancel (Esc), Connect (Return). "Save" when editing |

"Suggest loans" is a small button above the loans once a payback is ticked. The note is one optional line.

Screens, in `docs/status/N11b-screens/`:

- `window-difference-light.png`, `window-difference-dark.png`: a difference, no choice made yet
- `window-rest-light.png`: "Keep the rest open"
- `window-full-dark.png`: "Fully paid back", several currencies, settled up
- `window-even-light.png`, `window-even-dark.png`: even
- `card-light.png`, `card-dark.png`: the Connections card
- `list-light.png`, `list-dark.png`: the badges
- `editor-loan-light.png`, `editor-loan-dark.png`, `editor-payback-light.png`: the editor line
- `header-narrow.png`: the debt header at 1000 pt
