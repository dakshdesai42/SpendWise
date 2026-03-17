import WidgetKit
import SwiftUI

@main
struct SpendWiseWidgetBundle: WidgetBundle {
    var body: some Widget {
        SpendWiseMonthlyWidget()
    }
}

struct SpendWiseMonthlyWidget: Widget {
    let kind: String = "SpendWiseMonthlyWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: SpendWiseWidgetProvider()) { entry in
            SpendWiseWidgetEntryView(entry: entry)
                .containerBackground(.black, for: .widget)
        }
        .configurationDisplayName("Monthly Snapshot")
        .description("See your spending, income, and budget at a glance.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
