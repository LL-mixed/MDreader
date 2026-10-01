import SwiftUI

struct DocumentStatisticsView: View {
    @ObservedObject var statistics: DocumentStatistics

    var body: some View {
        ViewThatFits(in: .horizontal) {
            Text(statistics.summary())
            Text(statistics.summary(compact: true))
        }
        .font(.system(size: 11))
        .monospacedDigit()
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .padding(.horizontal, 12)
        .frame(maxWidth: 310)
        .help(statistics.help)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("文档统计")
        .accessibilityValue(statistics.summary())
    }
}
