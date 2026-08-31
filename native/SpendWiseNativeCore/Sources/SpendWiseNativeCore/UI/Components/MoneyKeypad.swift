#if canImport(SwiftUI)
import SwiftUI

// MARK: - The money-entry family
//
// One keypad, one expression engine, one hero display, one pinned dock —
// shared by every sheet that asks for an amount (entry composer, settle up,
// goal contribution, bill pay, budget edit). Amount entry feels identical
// everywhere: big number, in-app keypad, quick math with + and −.

// MARK: - AmountKeypadEngine

/// Owns the raw keypad expression ("1200+450") and exposes the evaluated,
/// display-ready amount. Value-type so sheets hold it as plain @State.
struct AmountKeypadEngine: Equatable {
    private(set) var expression: String = ""

    init() {}

    init(amount: Decimal) {
        expression = NSDecimalNumber(decimal: amount).stringValue
    }

    var isEmpty: Bool { expression.isEmpty }

    var isCompound: Bool { AmountExpression.isCompound(expression) }

    /// Evaluated value, nil when nothing valid has been typed.
    var amount: Decimal? {
        guard let value = AmountExpression.evaluate(expression), value > 0 else { return nil }
        return value
    }

    /// Grouped, display-ready text ("1,650" while typing "1200+450").
    var displayText: String {
        if isCompound {
            guard let value = AmountExpression.evaluate(expression), value > 0 else { return "" }
            return Self.grouped(NSDecimalNumber(decimal: value).stringValue)
        }
        return Self.grouped(expression)
    }

    /// The raw expression with a typographic minus, for the small line
    /// above the result.
    var expressionDisplay: String {
        expression.replacingOccurrences(of: "-", with: "−")
    }

    mutating func setAmount(_ value: Decimal) {
        expression = NSDecimalNumber(decimal: value).stringValue
    }

    mutating func clear() {
        expression = ""
    }

    /// Applies a keypad key. Returns true when the key was `.done`.
    @discardableResult
    mutating func handle(_ key: AmountKeypad.Key) -> Bool {
        switch key {
        case .digit(let digit):
            appendDigits(String(digit))
        case .doubleZero:
            appendDigits("00")
        case .decimal:
            let operand = currentOperand()
            guard !operand.contains(".") else { break }
            expression += operand.isEmpty ? "0." : "."
        case .plus, .minus:
            let symbol: Character = key == .plus ? "+" : "-"
            guard !expression.isEmpty else { break }
            if let last = expression.last, last == "+" || last == "-" {
                expression.removeLast()
            }
            if let last = expression.last, last == "." {
                expression.removeLast()
            }
            expression.append(symbol)
        case .backspace:
            guard !expression.isEmpty else { break }
            expression.removeLast()
        case .clear:
            expression = ""
        case .done:
            collapse()
            return true
        }
        return false
    }

    /// Collapses "1200+450" into "1650" — called on done and before save.
    mutating func collapse() {
        guard isCompound, let value = AmountExpression.evaluate(expression) else { return }
        expression = value > 0 ? NSDecimalNumber(decimal: value).stringValue : ""
    }

    private mutating func appendDigits(_ digits: String) {
        guard expression.count + digits.count <= 24 else { return }
        let operand = currentOperand()
        // Two decimal places per operand, tops.
        if let dotIndex = operand.lastIndex(of: ".") {
            let fraction = operand[operand.index(after: dotIndex)...]
            guard fraction.count + digits.count <= 2 else { return }
        }
        expression += digits
    }

    private func currentOperand() -> String {
        if let lastOpIndex = expression.lastIndex(where: { $0 == "+" || $0 == "-" }) {
            return String(expression[expression.index(after: lastOpIndex)...])
        }
        return expression
    }

    /// One shared grouping formatter — building a NumberFormatter per
    /// keystroke (this runs on every display-text change) is pure waste.
    private static let groupingFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.groupingSeparator = ","
        f.maximumFractionDigits = 0
        return f
    }()

    private static func grouped(_ text: String) -> String {
        let cleaned = text.replacingOccurrences(of: ",", with: "")
        guard !cleaned.isEmpty else { return "" }

        let parts = cleaned.split(separator: ".", maxSplits: 2)
        guard let integerPart = parts.first else { return cleaned }

        let digits = String(integerPart).filter(\.isNumber)
        guard !digits.isEmpty else {
            if cleaned.hasPrefix(".") { return "0." }
            return ""
        }

        let formatted = Self.groupingFormatter.string(from: NSNumber(value: Int(digits) ?? 0)) ?? digits

        if parts.count > 1 {
            let decimals = String(parts[1].prefix(2)).filter(\.isNumber)
            return "\(formatted).\(decimals)"
        } else if cleaned.hasSuffix(".") {
            return "\(formatted)."
        }
        return formatted
    }
}

// MARK: - KeypadHeroAmount

/// The standard "big number" display that pairs with the keypad. Tapping
/// it toggles the keypad in the host sheet.
struct KeypadHeroAmount: View {
    let engine: AmountKeypadEngine
    let currencyCode: String
    let accent: Color
    var placeholder: String = "0"
    var keypadVisible: Bool = true
    var onTap: () -> Void = {}

    var body: some View {
        Button {
            HapticFeedback.light()
            onTap()
        } label: {
            VStack(spacing: 6) {
                Text(currencyCode)
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textTertiary)
                    .tracking(1)

                if engine.isCompound, keypadVisible {
                    Text(engine.expressionDisplay)
                        .font(SpendWiseFont.callout.monospacedDigit())
                        .foregroundStyle(accent)
                        .transition(.opacity)
                }

                Text(engine.displayText.isEmpty ? placeholder : engine.displayText)
                    .font(SpendWiseFont.largeTitle)
                    .foregroundStyle(engine.displayText.isEmpty ? SpendWiseColors.textTertiary : SpendWiseColors.textPrimary)
                    .contentTransition(.numericText())
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)

                if let amount = engine.amount {
                    Text(CurrencyFormatter.format(amount, currencyCode: currencyCode))
                        .font(SpendWiseFont.moneyCaption)
                        .foregroundStyle(SpendWiseColors.textTertiary)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, SpendWiseSpacing.lg)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(SpendWiseAnimation.snappy, value: engine.displayText)
        .accessibilityLabel("Amount in \(currencyCode): \(engine.displayText.isEmpty ? "not set" : engine.displayText)")
        .accessibilityHint(keypadVisible ? "Hides the keypad" : "Opens the keypad")
    }
}

// MARK: - MoneySheetDock

/// Pinned bottom dock: the keypad (when active) above the sheet's action
/// buttons — the save action is always visible, never scrolled away.
struct MoneySheetDock<Actions: View>: View {
    let accent: Color
    let keypadVisible: Bool
    let onKey: (AmountKeypad.Key) -> Void
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        VStack(spacing: 0) {
            if keypadVisible {
                AmountKeypad(accent: accent, onKey: onKey)
                    .padding(.horizontal, SpendWiseSpacing.xl)
                    .padding(.top, SpendWiseSpacing.md)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            actions()
                .padding(.horizontal, SpendWiseSpacing.xl)
                .padding(.vertical, SpendWiseSpacing.md)
        }
        .background(
            SpendWiseColors.background
                .opacity(0.97)
                .ignoresSafeArea()
                .spendWiseDockShadow()
        )
        // A keypad is a direct response to a tap, so it SNAPS into thumb's
        // reach (spring) rather than floating up on an ease curve.
        .animation(SpendWiseAnimation.springTight, value: keypadVisible)
    }
}

// MARK: - AmountKeypad
//
// The in-app keypad: digits, two-decimal money entry, and quick math
// (+ / −) so "coffee 120 + samosa 45" never needs the calculator app.

struct AmountKeypad: View {
    enum Key: Equatable {
        case digit(Int)
        case doubleZero
        case decimal
        case plus
        case minus
        case backspace
        case clear
        case done
    }

    let accent: Color
    let onKey: (Key) -> Void

    private let rows: [[Key]] = [
        [.digit(7), .digit(8), .digit(9), .backspace],
        [.digit(4), .digit(5), .digit(6), .plus],
        [.digit(1), .digit(2), .digit(3), .minus],
        [.decimal, .digit(0), .doubleZero, .done]
    ]

    var body: some View {
        VStack(spacing: 8) {
            ForEach(0..<rows.count, id: \.self) { rowIndex in
                HStack(spacing: 8) {
                    ForEach(0..<rows[rowIndex].count, id: \.self) { colIndex in
                        keyButton(rows[rowIndex][colIndex])
                    }
                }
            }
        }
    }

    private func keyButton(_ key: Key) -> some View {
        Button {
            onKey(key)
        } label: {
            keyLabel(key)
                .frame(maxWidth: .infinity)
                .frame(height: 48)
                .background(keyBackground(key))
                .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous)
                        .strokeBorder(keyBorder(key), lineWidth: 0.5)
                )
        }
        .buttonStyle(.spendWiseTappable)
        .accessibilityLabel(keyAccessibilityLabel(key))
    }

    @ViewBuilder
    private func keyLabel(_ key: Key) -> some View {
        switch key {
        case .digit(let digit):
            Text("\(digit)")
                .font(SpendWiseFont.scaled(size: 22, weight: .medium).monospacedDigit())
                .foregroundStyle(SpendWiseColors.textPrimary)
        case .doubleZero:
            Text("00")
                .font(SpendWiseFont.scaled(size: 20, weight: .medium).monospacedDigit())
                .foregroundStyle(SpendWiseColors.textPrimary)
        case .decimal:
            Text(".")
                .font(SpendWiseFont.scaled(size: 24, weight: .semibold))
                .foregroundStyle(SpendWiseColors.textPrimary)
        case .plus:
            Image(systemName: "plus")
                .font(SpendWiseFont.scaled(size: 18, weight: .semibold))
                .foregroundStyle(accent)
        case .minus:
            Image(systemName: "minus")
                .font(SpendWiseFont.scaled(size: 18, weight: .semibold))
                .foregroundStyle(accent)
        case .backspace:
            Image(systemName: "delete.left")
                .font(SpendWiseFont.scaled(size: 18, weight: .medium))
                .foregroundStyle(SpendWiseColors.textSecondary)
        case .clear:
            Text("C")
                .font(SpendWiseFont.scaled(size: 18, weight: .semibold))
                .foregroundStyle(SpendWiseColors.textSecondary)
        case .done:
            Image(systemName: "checkmark")
                .font(SpendWiseFont.scaled(size: 18, weight: .bold))
                .foregroundStyle(.white)
        }
    }

    private func keyBackground(_ key: Key) -> Color {
        switch key {
        case .done: return accent
        case .plus, .minus: return accent.opacity(0.1)
        default: return SpendWiseColors.surface
        }
    }

    private func keyBorder(_ key: Key) -> Color {
        switch key {
        case .done: return accent.opacity(0.4)
        case .plus, .minus: return accent.opacity(0.25)
        default: return SpendWiseColors.surfaceBorder
        }
    }

    private func keyAccessibilityLabel(_ key: Key) -> String {
        switch key {
        case .digit(let digit): return "\(digit)"
        case .doubleZero: return "double zero"
        case .decimal: return "decimal point"
        case .plus: return "plus"
        case .minus: return "minus"
        case .backspace: return "delete"
        case .clear: return "clear"
        case .done: return "done, hide keypad"
        }
    }
}
#endif
