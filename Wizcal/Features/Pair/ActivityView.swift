import SwiftUI

/// 「お知らせ」: what the two did lately, newest first. Opening it marks everything read.
struct ActivityView: View {
    @Environment(PairStore.self) private var pair
    @Environment(\.dismiss) private var dismiss
    /// Unread state as it was when opened, so the dots stay while reading.
    @State private var unread: Set<String> = []

    var body: some View {
        NavigationStack {
            List(pair.activity) { item in
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: icon(item.kind))
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(item.kind.isMeet ? Color.meet : Color.primary)
                        .frame(width: 22)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(pair.message(for: item))
                            .font(.system(size: 15))
                        if let at = item.at {
                            Text(at, style: .relative)
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 0)
                    if unread.contains(item.id) {
                        Circle().fill(Color.brand).frame(width: 8, height: 8).padding(.top, 6)
                    }
                }
            }
            .listStyle(.plain)
            .overlay {
                if pair.activity.isEmpty {
                    ContentUnavailableView("お知らせはまだありません", systemImage: "bell")
                }
            }
            .navigationTitle("お知らせ")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                }
            }
        }
        .tint(.primary)
        .onAppear {
            unread = Set(pair.activity.filter { pair.isUnread($0) }.map(\.id))
            pair.markSeen()
        }
    }

    private func icon(_ kind: PairActivity.Kind) -> String {
        switch kind {
        case .added: "plus.circle"
        case .updated: "pencil.circle"
        case .deleted: "trash.circle"
        case .meetProposed: "heart"
        case .meetConfirmed: "heart.fill"
        case .meetCancelled: "heart.slash"
        }
    }
}

extension PairActivity.Kind {
    var isMeet: Bool {
        self == .meetProposed || self == .meetConfirmed || self == .meetCancelled
    }
}

/// The partner's latest news while the app is open, at the top of the screen.
struct PairBanner: View {
    @Environment(PairStore.self) private var pair
    var onOpen: () -> Void

    var body: some View {
        if let item = pair.banner {
            Button {
                pair.dismissBanner()
                onOpen()
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: item.kind.isMeet ? "heart.fill" : "calendar")
                        .foregroundStyle(item.kind.isMeet ? Color.meet : Color.brand)
                    Text(pair.message(for: item))
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .glassEffect(.regular, in: .rect(cornerRadius: 20))
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 12)
            .transition(.move(edge: .top).combined(with: .opacity))
            .id(item.id)
        }
    }
}
