import Testing
import Foundation
@testable import SpendWiseNativeCore

@Suite("Amount expression quick math")
struct AmountExpressionTests {
    @Test("Plain numbers pass through")
    func plainNumber() {
        #expect(AmountExpression.evaluate("6.50") == Decimal(string: "6.50"))
        #expect(AmountExpression.evaluate("1,200") == 1200)
        #expect(AmountExpression.evaluate("") == nil)
        #expect(AmountExpression.evaluate(".") == nil)
    }

    @Test("Adds and subtracts left to right")
    func arithmetic() {
        #expect(AmountExpression.evaluate("120+45") == 165)
        #expect(AmountExpression.evaluate("120+45-20") == 145)
        #expect(AmountExpression.evaluate("10.50+0.25") == Decimal(string: "10.75"))
    }

    @Test("Trailing operator is ignored while typing")
    func trailingOperator() {
        #expect(AmountExpression.evaluate("120+") == 120)
        #expect(AmountExpression.evaluate("120+45-") == 165)
    }

    @Test("Compound detection skips plain and signed numbers")
    func compoundDetection() {
        #expect(AmountExpression.isCompound("120+45"))
        #expect(!AmountExpression.isCompound("120"))
        #expect(!AmountExpression.isCompound("-120"))
        #expect(AmountExpression.isCompound("120-45"))
    }

    @Test("Rejects garbage")
    func garbage() {
        #expect(AmountExpression.evaluate("abc") == nil)
        #expect(AmountExpression.evaluate("12x4") == nil)
    }
}
