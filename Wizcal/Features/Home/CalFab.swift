import SwiftUI

/// Cal's ＋. A tap adds an event (or confirms a move / duplicate).
struct CalFab: View {
    let icon: String
    /// The same size as the other bottom button (a glass button's circle), measured by the caller.
    let size: CGFloat
    let disabled: Bool
    var onTap: () -> Void

    var body: some View {
        Button {
            if !disabled { onTap() }
        } label: {
            Image(systemName: icon)
                .font(.system(size: 26.4, weight: .semibold))
                .foregroundStyle(Color(.systemBackground))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: size, height: size)
                .glassEffect(.regular.tint(Color.primary).interactive(), in: .circle)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .opacity(disabled ? 0.5 : 1)
        .padding(20)
    }
}
