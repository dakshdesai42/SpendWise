# Add Expense — Final Redesign Plan

## The one principle

**Differentiate by function; retire the uniform capsule; make the card *be* the entry.**

Today every control in the sheet is the same pill with the same tint, so a
pick-one choice, a toggle, and a "reveal a field" button all look identical.
Three separate sparkle-badged "assistant" surfaces compete for the same glance.
The amount floats outside the card it belongs to. The redesign fixes all of
this by giving each control a shape that matches its job, and by collapsing the
intelligence into one place.

---

## Target card anatomy (end state)

Top to bottom, one stable card that reads as the entry itself:

1. **Magic bar** (unchanged position) — the one-line natural-language input.
2. **Assist strip** — a single row directly under the magic bar: everything the
   app did for you (parsed + filled-from-history) as tappable pills with one
   Undo. Replaces three surfaces.
3. **The entry card**, whose *top row is the amount*: merchant logo + name on
   the left, large right-aligned amount on the right. Tapping the amount raises
   the in-app keypad.
4. **Category** — ranked chips (rounded-rect, no borders on the unselected),
   with an "All" that opens a bottom drawer instead of inflating the card.
5. **When** — a compact segmented control (Today / Yesterday / date), no header
   label.
6. **Options** — Repeats / Avoidable / Note as a small settings-style list
   (icon + label + trailing switch/chevron), not three more pills.
7. **Inline duplicate banner** (only when relevant) — quiet, inside the card.
8. **Save row** — `Add ₹250 · Food` (dynamic) + `Save & New`.

---

## Work items

Each item notes **what**, **how**, primary **files**, and rough **effort** (S/M/L).

### A. Collapse three "assistant" surfaces into one — *(your #1)*  ·  M
- **What:** unify the live-preview pills, `smartFillUndoPill`, and the sparkle on
  `merchantStatusLine` into a single "assist strip" under the magic bar. One
  mental model: *the app guessed these — tap to fix, or Undo.*
- **How:** new `assistStrip` view driven by one source of truth (parsed values +
  smart-fill provenance). Pills are tappable (jump to field); a single trailing
  Undo reverts machine-written fields. Retire `livePreviewRow`,
  `smartFillUndoPill`, and the sparkle branch of `merchantStatusLine`.
- **Files:** `EntryComposerSheet.swift`.

### B. Amount becomes the card's hero top row — *(your #2)*  ·  M
- **What:** move the big amount from its own floating section into the card as
  the first row, right-aligned beside the merchant logo + name. Removes vertical
  length and reconnects amount to entry.
- **How:** fold `heroAmount` into `merchantRow` as a two-column header (logo+name
  | amount). Delete the standalone `heroAmount` section from the body stack.
- **Files:** `EntryComposerSheet.swift`.

### C. Real keypad with quick math — *(your #3)*  ·  M (mostly wiring) → L (with × ÷)
- **What:** replace the system `.decimalPad` on the amount with the in-app keypad
  so `12.50 + 8` resolves inline.
- **Reality check:** the engine **already exists and is unused** —
  `AmountKeypadEngine`, `AmountKeypad`, and `AmountExpression.evaluate` in
  `MoneyKeypad.swift` already do grouped display, a hero readout, and `+`/`−`
  math. This is wiring, not building.
- **How:** tapping the amount top row (B) presents `AmountKeypad` in the bottom
  dock instead of the system keyboard; bind it to `amountText`. **Decision:** the
  existing engine is `+`/`−` only — add `×`/`÷` (and `=`) to `AmountKeypad.Key`
  and `AmountExpression`, or ship `+`/`−` first.
- **Files:** `MoneyKeypad.swift`, `EntryComposerSheet.swift`.

### D. Tame the category area — *(your #4)*  ·  M
- **What:** keep the ranked chips (most-used first, selected rides first — these
  are good), but make **All** open a lightweight bottom drawer/slide-over instead
  of expanding a grid inside the scroll view. Kills the jankiest moment in the
  sheet.
- **How:** replace `allCategoriesChip` + inline `allCategoriesGrid` +
  scroll-to-anchor with a `.sheet`/drawer presenting the full grid. The card
  stays a fixed height. (This supersedes the earlier auto-scroll band-aid.)
- **Files:** `EntryComposerSheet.swift` (+ small new drawer view).

### E. Merge the two chip rows, drop labels — *(your #5)*  ·  S/M
- **What:** remove the `CATEGORY` and `WHEN` header labels; category chips speak
  for themselves; date becomes a segmented control (Today / Yesterday / calendar
  showing the picked date). Saves ~80pt of height → less scrolling with the
  keyboard up.
- **How:** delete the two `SheetSectionLabel`/`Text("CATEGORY"/"WHEN")` headers;
  convert `dateChipRow` (3 capsules) into one segmented control.
- **Files:** `EntryComposerSheet.swift`.

### F. Save button confirms the payload — *(your #6)*  ·  S
- **What:** `Add Expense` → `Add ₹250 · Food`, updating live as you type. Free
  sanity check at the moment of commitment. `Save & New` stays as-is.
- **How:** compute a dynamic title from `amountText` + selected category; feed it
  to the primary button in `bottomDock`. Fall back to `Add Expense` when empty.
- **Files:** `EntryComposerSheet.swift`.

### G. Inline duplicate warning, not a modal — *(your #7)*  ·  M
- **What:** replace the mid-flow `.alert("Possible Duplicate")` with a quiet
  banner inside the card — *"Looks like a duplicate of yesterday's ₹250
  Starbucks"* + `Add anyway` text button. Same protection, no interruption.
- **How:** convert the alert path to inline state that renders a banner in the
  card; `Add anyway` proceeds with the existing submit path.
- **Files:** `EntryComposerSheet.swift`.

### H. Cross-cutting restyle: kill the pill  ·  M
- **What:** the visual half of the principle. Swap `Capsule()` for soft
  rounded-rects (`SpendWiseRadius.sm`) across controls; drop borders on
  *unselected* controls and carry state with a single tonal accent fill; render
  Repeats / Avoidable / Note as settings rows rather than chips.
- **How:** a pass over the `Capsule()` call sites (category chips, date, options,
  suggestion chip) + a new `optionRow` for the settings list.
- **Files:** `EntryComposerSheet.swift`, possibly small helpers in
  `Components/`.

---

## Suggested sequence

- **Phase 1 — structure & height (fast wins, low risk):** B (amount in card),
  E (merge rows + segmented date), F (dynamic save button). Immediately shorter,
  clearer card.
- **Phase 2 — restyle pass:** H (retire pills, settings rows). Locks the new look
  before layering intelligence on top.
- **Phase 3 — intelligence consolidation:** A (assist strip), G (inline duplicate
  banner). One coherent "the app helped" story.
- **Phase 4 — keypad:** C (wire `MoneyKeypad`, decide `×`/`÷`).
- **Phase 5 — category drawer:** D.

Rationale: each phase leaves the sheet shippable, and the cheap structural wins
land first so you can feel the direction before the bigger lifts.

---

## Decisions to confirm

1. **Keypad operators:** ship with the existing `+`/`−` engine, or invest in full
   `+ − × ÷ =` now?
2. **Amount input model:** custom keypad *replaces* the system keyboard for the
   amount (magic bar still fills it), correct? Or keep system pad as a fallback?
3. **Start point:** begin at Phase 1, or reorder anything?

---

## What already exists (reduces effort)
- `MoneyKeypad.swift` — full keypad engine + display, unused. (Item C.)
- Ranked category chips with selected-rides-first — keep as-is. (Item D/E.)
- `Save & New` placement — leave alone. (Item F.)
