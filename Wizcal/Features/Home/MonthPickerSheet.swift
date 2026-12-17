import SwiftUI

/// Year + 4×3 month grid. The years page sideways and snap into place (like CSS scroll-snap);
/// the chevrons in the side margins step one year.
struct MonthPickerSheet: View {
    let selected: Date
    var onPick: (Date) -> Void

    @Environment(\.dismiss) private var dismiss
    /// The year page the scroll view rests on.
    @State private var year: Int?

    private static let yearSpan = 100
    private let cellWidth: CGFloat = 66
    private let cellHeight: CGFloat = 60
    private let rowSpacing: CGFloat = 8

    init(selected: Date, onPick: @escaping (Date) -> Void) {
        self.selected = selected
        self.onPick = onPick
        _year = State(initialValue: CalendarMath.calendar.component(.year, from: selected))
    }

    private var selectedYear: Int { CalendarMath.calendar.component(.year, from: selected) }
    private var selectedMonth: Int { CalendarMath.calendar.component(.month, from: selected) }
    private var thisYear: Int { CalendarMath.calendar.component(.year, from: .now) }
    private var thisMonth: Int { CalendarMath.calendar.component(.month, from: .now) }
    private var years: ClosedRange<Int> { (thisYear - Self.yearSpan)...(thisYear + Self.yearSpan) }
    private var shownYear: Int { year ?? selectedYear }

    var body: some View {
        NavigationStack {
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(years, id: \.self) { page in
                        monthGrid(page)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .containerRelativeFrame(.horizontal)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollIndicators(.hidden)
            .scrollPosition(id: $year)
            .sensoryFeedback(.selection, trigger: year)
            .overlay {
                HStack {
                    sideButton(-1, icon: "chevron.left")
                    Spacer()
                    sideButton(1, icon: "chevron.right")
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                    }
                }
                ToolbarItem(placement: .principal) {
                    Text(String(shownYear))
                        .font(.system(size: 20, weight: .bold))
                        .monospacedDigit()
                        .contentTransition(.numericText(value: Double(shownYear)))
                        .animation(.snappy, value: shownYear)
                }
                // Back to this year; only while away from it.
                if shownYear != thisYear {
                    ToolbarItem(placement: .primaryAction) {
                        Button { scroll(to: thisYear) } label: {
                            Image(systemName: "arrow.uturn.left")
                        }
                    }
                }
            }
        }
        .tint(.primary)
    }

    private func monthGrid(_ year: Int) -> some View {
        VStack(spacing: rowSpacing) {
            ForEach(0..<3, id: \.self) { row in
                HStack(spacing: 0) {
                    ForEach(1...4, id: \.self) { column in
                        monthCell(year, row * 4 + column)
                    }
                }
            }
        }
        .frame(width: cellWidth * 4, height: cellHeight * 3 + rowSpacing * 2)
    }

    private func monthCell(_ year: Int, _ month: Int) -> some View {
        let isSelected = year == selectedYear && month == selectedMonth
        let isThisMonth = year == thisYear && month == thisMonth
        return Button {
            pick(year, month)
        } label: {
            Text("\(month)")
                .font(.system(size: 20, weight: isSelected || isThisMonth ? .bold : .regular))
                .monospacedDigit()
                .foregroundStyle(isSelected ? Color.white : isThisMonth ? Color.brand : Color.primary)
                .frame(width: 50, height: 50)
                .background {
                    if isSelected { Circle().fill(Color.brand) }
                }
                .frame(width: cellWidth, height: cellHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// A chevron in the side margin; only the chevron's column takes taps, so the grid still swipes.
    private func sideButton(_ delta: Int, icon: String) -> some View {
        Button {
            scroll(to: shownYear + delta)
        } label: {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 44)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func scroll(to target: Int) {
        guard years.contains(target) else { return }
        withAnimation(.snappy) { year = target }
    }

    private func pick(_ year: Int, _ month: Int) {
        if let date = CalendarMath.calendar.date(from: DateComponents(year: year, month: month, day: 1)) {
            onPick(date)
        }
        dismiss()
    }
}
