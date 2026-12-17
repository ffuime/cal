import SwiftUI

/// Year + 4×3 month tiles. The years page sideways and snap into place (like CSS scroll-snap);
/// the chevrons beside the year step one year.
struct MonthPickerSheet: View {
    let selected: Date
    var onPick: (Date) -> Void

    @Environment(\.dismiss) private var dismiss
    /// The year page the scroll view rests on.
    @State private var year: Int?

    /// Height that fits the toolbar and three rows of tiles; HomeView sizes the sheet with it.
    static let height: CGFloat = 330

    private static let yearSpan = 100
    private let spacing: CGFloat = 10
    private let tileHeight: CGFloat = 56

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
                            .padding(.horizontal, 20)
                            .containerRelativeFrame(.horizontal)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollIndicators(.hidden)
            .scrollPosition(id: $year)
            .sensoryFeedback(.selection, trigger: year)
            .contentMargins(.top, 6, for: .scrollContent)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                    }
                }
                ToolbarItem(placement: .principal) {
                    yearStepper
                }
                // Back to this month; only while away from this year.
                if shownYear != thisYear {
                    ToolbarItem(placement: .primaryAction) {
                        Button("今月") { pick(thisYear, thisMonth) }
                            .font(.system(size: 15, weight: .semibold))
                    }
                }
            }
        }
        .tint(.primary)
    }

    /// ‹ 2026年 › — the year in the middle, a chevron to each side.
    private var yearStepper: some View {
        HStack(spacing: 2) {
            stepButton(-1, icon: "chevron.left")
            Text("\(String(shownYear))年")
                .font(.system(size: 19, weight: .bold))
                .monospacedDigit()
                .contentTransition(.numericText(value: Double(shownYear)))
                .animation(.snappy, value: shownYear)
                .frame(minWidth: 84)
            stepButton(1, icon: "chevron.right")
        }
    }

    private func stepButton(_ delta: Int, icon: String) -> some View {
        Button {
            scroll(to: shownYear + delta)
        } label: {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(.secondary)
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!years.contains(shownYear + delta))
    }

    private func monthGrid(_ year: Int) -> some View {
        Grid(horizontalSpacing: spacing, verticalSpacing: spacing) {
            ForEach(0..<3, id: \.self) { row in
                GridRow {
                    ForEach(1...4, id: \.self) { column in
                        monthTile(year, row * 4 + column)
                    }
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func monthTile(_ year: Int, _ month: Int) -> some View {
        let isSelected = year == selectedYear && month == selectedMonth
        let isThisMonth = year == thisYear && month == thisMonth
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return Button {
            pick(year, month)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 1) {
                Text("\(month)")
                    .font(.system(size: 22, weight: isSelected || isThisMonth ? .bold : .semibold))
                    .monospacedDigit()
                Text("月")
                    .font(.system(size: 12, weight: .semibold))
                    .opacity(0.7)
            }
            .foregroundStyle(isSelected ? Color.white : isThisMonth ? Color.brand : Color.primary)
            .frame(maxWidth: .infinity)
            .frame(height: tileHeight)
            .background {
                if isSelected {
                    shape.fill(Color.brand)
                } else {
                    shape.fill(Color(.tertiarySystemFill))
                }
            }
            .overlay {
                // This month keeps a brand ring so it is found at a glance.
                if isThisMonth && !isSelected {
                    shape.strokeBorder(Color.brand, lineWidth: 1.5)
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(TileButtonStyle())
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

/// Shrinks a little while pressed.
private struct TileButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .animation(.snappy(duration: 0.18), value: configuration.isPressed)
    }
}
