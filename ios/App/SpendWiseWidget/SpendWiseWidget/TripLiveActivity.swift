import WidgetKit
import SwiftUI
import SpendWiseShared
#if canImport(ActivityKit)
import ActivityKit

// MARK: - Trip Live Activity
//
// The trip, pinned to the Lock Screen: running total, your share, and a
// one-tap door back into the group (or straight into logging). Brand
// colors are hardcoded — the widget extension doesn't link the design
// system, and these two blues ARE the identity.
struct TripLiveActivity: Widget {
    private static let electricBlue = Color(red: 0x14 / 255, green: 0x6E / 255, blue: 0xF5 / 255)
    private static let cyan = Color(red: 0x3E / 255, green: 0xC6 / 255, blue: 0xE0 / 255)
    private static let canvas = Color(red: 0x07 / 255, green: 0x0B / 255, blue: 0x14 / 255)

    /// The group's own face: its emoji when set, else its kind symbol
    /// (airplane for trips, house for home, two people for couples…).
    /// Same slot, same size — only the identity changes.
    @ViewBuilder
    private func identityGlyph(_ context: ActivityViewContext<TripActivityAttributes>, size: CGFloat) -> some View {
        if let emoji = context.attributes.coverEmoji, !emoji.isEmpty {
            Text(emoji)
                .font(.system(size: size))
        } else {
            Image(systemName: context.attributes.kindSymbol)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(Self.cyan)
        }
    }

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TripActivityAttributes.self) { context in
            lockScreen(context)
                .activityBackgroundTint(Self.canvas)
                .activitySystemActionForegroundColor(Self.cyan)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Text(context.attributes.groupName)
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .lineLimit(1)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(Self.money(context.state.totalSpent, context.state.currencyCode))
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                        .foregroundStyle(Self.cyan)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack {
                        Text(Self.netLine(context.state))
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Link(destination: URL(string: "spendwise://add")!) {
                            Image(systemName: "plus.circle.fill")
                                .font(.system(size: 22))
                                .foregroundStyle(Self.electricBlue)
                        }
                    }
                }
            } compactLeading: {
                identityGlyph(context, size: 14)
            } compactTrailing: {
                Text(Self.money(context.state.totalSpent, context.state.currencyCode))
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundStyle(Self.cyan)
            } minimal: {
                identityGlyph(context, size: 14)
            }
            .widgetURL(URL(string: "spendwise://group/\(context.attributes.groupId)"))
        }
    }

    // MARK: Lock screen card

    @ViewBuilder
    private func lockScreen(_ context: ActivityViewContext<TripActivityAttributes>) -> some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    identityGlyph(context, size: 11)
                    Text(context.attributes.groupName)
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.85))
                        .lineLimit(1)
                }

                Text(Self.money(context.state.totalSpent, context.state.currencyCode))
                    .font(.system(size: 26, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .contentTransition(.numericText())

                Text(Self.netLine(context.state))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(context.state.yourNet < 0 ? Color.orange.opacity(0.9) : Self.cyan.opacity(0.9))
            }

            Spacer(minLength: 8)

            // The one action a trip needs at arm's length: log the thing
            // you just paid for.
            Link(destination: URL(string: "spendwise://add")!) {
                VStack(spacing: 3) {
                    Image(systemName: "plus")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(Circle().fill(Self.electricBlue))
                    Text("Log")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.6))
                }
            }
        }
        .padding(16)
        .widgetURL(URL(string: "spendwise://group/\(context.attributes.groupId)"))
    }

    // MARK: Formatting

    private static func money(_ value: Double, _ code: String) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = code
        formatter.maximumFractionDigits = 0
        return formatter.string(from: NSNumber(value: value)) ?? "\(code) \(Int(value))"
    }

    private static func netLine(_ state: TripActivityAttributes.ContentState) -> String {
        let bills = "\(state.billCount) \(state.billCount == 1 ? "bill" : "bills")"
        if abs(state.yourNet) < 0.01 {
            return "\(bills) · all square"
        }
        let amount = money(abs(state.yourNet), state.currencyCode)
        return state.yourNet < 0 ? "\(bills) · you owe \(amount)" : "\(bills) · you're owed \(amount)"
    }
}
#endif
