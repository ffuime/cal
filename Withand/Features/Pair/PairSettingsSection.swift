import SwiftUI

/// 「ふたりで使う」 in Settings: your name, inviting or joining by code, and leaving the pair.
struct PairSettingsSection: View {
    @Environment(PairStore.self) private var pair
    @Environment(MeetDayStore.self) private var meetDays
    @State private var name = ""
    @State private var code = ""
    @State private var working = false
    @State private var confirmLeave = false
    @State private var errorMessage: String?

    var body: some View {
        Section {
            content
        } header: {
            Text("ふたりで使う")
        } footer: {
            footer
        }
        .onAppear { name = pair.myName }
        .confirmationDialog("ペアを解除しますか？", isPresented: $confirmLeave, titleVisibility: .visible) {
            Button("ペアを解除", role: .destructive) { run { try await pair.leave() } }
            Button("キャンセル", role: .cancel) {}
        } message: {
            Text("ふたりの予定と会う日は、相手の側には残ります。")
        }
        .errorAlert($errorMessage)
    }

    @ViewBuilder
    private var content: some View {
        switch pair.status {
        case .unconfigured:
            Label("Firebase が設定されていません", systemImage: "exclamationmark.triangle")
                .foregroundStyle(.secondary)
        case .signingIn:
            HStack {
                ProgressView()
                Text("接続中…").foregroundStyle(.secondary)
            }
        case .failed(let message):
            VStack(alignment: .leading, spacing: 6) {
                Label("接続できませんでした", systemImage: "wifi.exclamationmark")
                Text(message).font(.system(size: 12)).foregroundStyle(.secondary)
                Button("再試行") { Task { await pair.start() } }
            }
        case .ready:
            TextField("あなたの名前", text: $name)
                .submitLabel(.done)
                .onSubmit { pair.updateName(name) }
            if pair.isPaired {
                LabeledContent("相手", value: pair.partnerName)
                Button("通知を許可") { PairStore.requestNotificationPermission() }
                Button("ペアを解除", role: .destructive) { confirmLeave = true }
            } else {
                inviteRows
            }
        }
    }

    @ViewBuilder
    private var inviteRows: some View {
        if let invite = pair.invite {
            VStack(alignment: .leading, spacing: 4) {
                Text("招待コード").font(.system(size: 12)).foregroundStyle(.secondary)
                Text(invite.code)
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .textSelection(.enabled)
                Text("\(Fmt.shortDate(invite.expires)) \(Fmt.time(invite.expires)) まで有効")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            ShareLink(item: "Withand. の招待コード：\(invite.code)") {
                Label("コードを送る", systemImage: "square.and.arrow.up")
            }
        } else {
            Button {
                pair.updateName(name)
                run { try await pair.createInvite() }
            } label: {
                Label("招待コードを発行", systemImage: "person.badge.plus")
            }
            .disabled(working)
        }
        HStack {
            TextField("相手の招待コード（6桁）", text: $code)
                .keyboardType(.numberPad)
            Button("参加") {
                pair.updateName(name)
                let keys = meetDays.localKeys
                run { try await pair.join(code: code, localHearts: keys) }
            }
            .disabled(working || code.filter(\.isNumber).count != 6)
        }
    }

    @ViewBuilder
    private var footer: some View {
        switch pair.status {
        case .unconfigured:
            Text("このビルドには GoogleService-Info.plist が入っていません。docs/FIREBASE_SETUP.md の手順で設定してください。")
        case .ready where !pair.isPaired:
            Text("どちらかが招待コードを発行し、もう一方が入力するとペアになります。ペアになると「相手と共有する」予定と会う日のハートがふたりで共有されます。")
        case .ready:
            Text("相手の変更は、アプリを開いている間はすぐに届きます。アプリを閉じている間は、iOS が許す範囲で時々確認して通知します。")
        default:
            EmptyView()
        }
    }

    private func run(_ work: @escaping () async throws -> Void) {
        working = true
        Task {
            do { try await work() } catch { errorMessage = error.localizedDescription }
            working = false
        }
    }
}
