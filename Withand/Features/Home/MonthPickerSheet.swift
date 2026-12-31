import SwiftUI

/// Year + 4×3 months. The years page sideways and snap into place (like CSS scroll-snap);
/// the chevrons beside the year step one year, and tapping the year turns the months into a year wheel.
struct MonthPickerSheet: View {
    let selected: Date
    var onPick: (Date) -> Void

    @Environment(\.dismiss) private var dismiss
    /// The year page the scroll view rests on.
    @State private var year: Int?
    @State private var pickingYear = false

    /// Height that fits the toolbar and three rows of months with the same generous space above and below; HomeView sizes the sheet with it.
    static let height: CGFloat = 400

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
            Group {
                if pickingYear {
                    yearWheel
                } else {
                    monthPages
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .sensoryFeedback(.selection, trigger: year)
            // Reach under the home indicator so the grid sits halfway between the bar and the sheet's bottom edge.
            .ignoresSafeArea(edges: .bottom)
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

    private var monthPages: some View {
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
    }

    private var yearWheel: some View {
        Picker("年", selection: Binding(get: { shownYear }, set: { year = $0 })) {
            ForEach(years, id: \.self) { Text("\(String($0))年").tag($0) }
        }
        .pickerStyle(.wheel)
        .labelsHidden()
        .padding(.horizontal, 20)
    }

    /// ‹ 2026年 › — the year in the middle, a chevron to each side.
    private var yearStepper: some View {
        HStack(spacing: 2) {
            stepButton(-1, icon: "chevron.left")
            Button {
                withAnimation(.snappy) { pickingYear.toggle() }
            } label: {
                HStack(spacing: 4) {
                    Text("\(String(shownYear))年")
                        .font(.system(size: 19, weight: .bold))
                        .monospacedDigit()
                        .contentTransition(.numericText(value: Double(shownYear)))
                        .animation(.snappy, value: shownYear)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .bold))
                        .rotationEffect(.degrees(pickingYear ? 180 : 0))
                }
                .frame(minWidth: 96, minHeight: 32)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(pickingYear ? "月の選択に戻る" : "年を選ぶ")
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
        .frame(maxHeight: .infinity, alignment: .center)
    }

    private func monthTile(_ year: Int, _ month: Int) -> some View {
        let isSelected = year == selectedYear && month == selectedMonth
        let isThisMonth = year == thisYear && month == thisMonth
        return Button {
            pick(year, month)
        } label: {
            Text("\(month)")
                .font(.system(size: 22, weight: isSelected || isThisMonth ? .bold : .medium))
                .monospacedDigit()
                .foregroundStyle(isSelected ? Color.white : isThisMonth ? Color.brand : Color.primary)
                .frame(width: tileHeight, height: tileHeight)
                // Plain buttons: only the selected month sits on a filled circle; this month is told by its brand color.
                .background {
                    if isSelected { Circle().fill(Color.brand) }
                }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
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
