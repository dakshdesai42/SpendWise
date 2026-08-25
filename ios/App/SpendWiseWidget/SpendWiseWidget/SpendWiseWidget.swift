import WidgetKit
import SwiftUI

import AppIntents

@main
struct SpendWiseWidgetBundle: WidgetBundle {
    var body: some Widget {
        SpendWiseMonthlyWidget()
        // The trip, pinned to the Lock Screen while it's happening.
        TripLiveActivity()
        // Control Center / Lock Screen / Action Button quick-add (iOS 18+).
        if #available(iOS 18.0, *) {
            SpendWiseQuickAddControl()
        }
    }
}

// MARK: - Control Center / Lock Screen control
//
// A one-tap "log my usual" control: it logs the user's most frequent preset
// (read from the shared snapshot) without opening the app. For arbitrary
// amounts, "Hey Siri, add $12 lunch" handles it via the app's LogExpenseIntent.

@available(iOS 18.0, *)
struct SpendWiseQuickAddControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.spendwise42.app.quickadd") {
            ControlWidgetButton(action: LogTopQuickAddIntent()) {
                Label("Quick Add", systemImage: "plus.circle.fill")
            }
        }
        .displayName("SpendWise Quick Add")
        .description("Log your most frequent purchase in one tap.")
    }
}

struct SpendWiseMonthlyWidget: Widget {
    let kind: String = "SpendWiseMonthlyWidget"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(
            kind: kind,
            intent: SpendWiseWidgetConfigurationIntent.self,
            provider: SpendWiseWidgetProvider()
        ) { entry in
            SpendWiseWidgetEntryView(entry: entry)
                .containerBackground(for: .widget) {
                    // The app's Midnight canvas — the widget reads as a
                    // window into SpendWise, not a generic dark tile.
                    WidgetPalette.background
                }
        }
        .configurationDisplayName("SpendWise")
        .description("Pick a focus: Today, Budget, Bills, or a full Overview.")
        .supportedFamilies([
            .systemSmall, .systemMedium, .systemLarge,
            .accessoryCircular, .accessoryRectangular, .accessoryInline
        ])
    }
}
