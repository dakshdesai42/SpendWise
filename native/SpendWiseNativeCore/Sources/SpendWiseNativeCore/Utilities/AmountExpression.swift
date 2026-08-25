import Foundation

// MARK: - AmountExpression
//
// The composer keypad's quick-math engine: "120+45-20" → 145. Left-to-right
// addition and subtraction only — enough to sum a receipt without leaving
// the amount field, simple enough to never surprise.

public enum AmountExpression {

    /// True if the string contains an operator between operands (i.e. it is
    /// an expression, not a plain number).
    public static func isCompound(_ expression: String) -> Bool {
        let trimmed = expression.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return false }
        // Skip a leading sign; any operator after position 0 makes it compound.
        return trimmed.dropFirst().contains(where: { $0 == "+" || $0 == "-" })
    }

    /// Evaluates a left-to-right +/− expression. A trailing operator is
    /// ignored ("120+" → 120), so live typing always has a value. Returns
    /// nil when no leading number exists.
    public static func evaluate(_ expression: String) -> Decimal? {
        let cleaned = expression
            .replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "−", with: "-") // typographic minus
        guard !cleaned.isEmpty else { return nil }

        var result: Decimal?
        var pendingOp: Character = "+"
        var operand = ""

        func flush() {
            defer { operand = "" }
            // A BARE SEPARATOR OR SIGN IS NOT A NUMBER.
            //
            // `Decimal(string:)` is lenient: ".", "-" and "+" all parse as 0.
            // So an amount field that accepted "." produced a zero-value entry
            // instead of refusing the input. Require at least one digit.
            guard operand.contains(where: \.isNumber),
                  let value = Decimal(string: operand) else { return }
            switch (result, pendingOp) {
            case (nil, _):
                result = pendingOp == "-" ? -value : value
            case (let current?, "+"):
                result = current + value
            case (let current?, "-"):
                result = current - value
            default:
                break
            }
        }

        for (index, char) in cleaned.enumerated() {
            if char.isNumber || char == "." {
                operand.append(char)
            } else if char == "+" || char == "-" {
                if index == 0 {
                    // Leading sign belongs to the first operand.
                    if char == "-" { operand.append(char) }
                    continue
                }
                flush()
                pendingOp = char
            } else {
                return nil // unknown character — not an amount
            }
        }
        flush()
        return result
    }
}
