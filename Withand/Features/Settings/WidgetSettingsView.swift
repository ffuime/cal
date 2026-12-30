import PhotosUI
import SwiftUI
import WidgetKit

/// The widget's background, the wallpaper behind it for 「透明」 (from two Home Screen screenshots), and how it's doing.
struct WidgetSettingsView: View {
    @Environment(PairStore.self) private var pair
    @AppStorage(SettingsKey.widgetBackground, store: AppGroup.defaults) private var background = "light"
    @State private var log: String?
    @State private var placed = 0

    @State private var picks: [PhotosPickerItem] = []
    @State private var registered: [TransparentBackground.Size] = []
    @State private var reachesWidget = SharedStore.reachesWidget
    @State private var working = false
    @State private var message: String?
    @State private var errorMessage: String?

    var body: some View {
        Form {
            Section {
                Picker("背景", selection: $background) {
                    Text("ライト").tag("light")
                    Text("ダーク").tag("dark")
                    Text("透明").tag("transparent")
                }
                .onChange(of: background) { WidgetBridge.publish(pair: pair) }
            } footer: {
                Text("「今週の予定」ウィジェットの背景です。「今週の予定（個別設定）」は、ウィジェットを長押しして変えられます。")
            }

            if !reachesWidget {
                Section {
                    Label("アプリとウィジェットの間でデータを共有できていません。ウィジェットをホーム画面に置いてから、この画面を開き直してください。", systemImage: "exclamationmark.triangle")
                        .font(.system(size: 14))
                }
            } else {
                Section("透明な背景の登録") {
                    step(1, "上の「背景」を「透明」にします。ホーム画面のウィジェットがピンク色になります。")
                    step(2, "ピンク色のウィジェットが見えるホーム画面のスクリーンショットを撮ります。")
                    step(3, "ホーム画面を長押しして、いちばん右の何もないページでもう1枚撮ります。")
                    PhotosPicker(selection: $picks, maxSelectionCount: 2, matching: .images) {
                        HStack {
                            Label("2枚を選んで登録", systemImage: "photo.on.rectangle")
                                .fontWeight(.semibold)
                            Spacer()
                            if working { ProgressView() }
                        }
                    }
                    .disabled(working)
                    if let message {
                        Label(message, systemImage: "checkmark.circle.fill")
                            .foregroundStyle(Color.brand)
                    }
                    Text("後ろの壁紙を切り取って背景にします。ウィジェットの位置や壁紙を変えたときは、登録し直してください。")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }

                if !registered.isEmpty {
                    Section("登録済み") {
                        ForEach(registered, id: \.self) { size in
                            HStack {
                                Text(size.label)
                                Spacer()
                                Button("登録し直す") {
                                    TransparentBackground.remove(size)
                                    message = nil
                                    refresh()
                                }
                                .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }

            Section("ウィジェットの状態") {
                LabeledContent("置いてある数", value: "\(placed)")
                Text(log ?? "まだ一度も動いていません")
                LabeledContent("App Group", value: AppGroup.container == nil ? "なし" : "あり")
                LabeledContent("キーチェーン", value: SharedStore.keychainGroup ?? "なし")
                Button("ウィジェットを更新") {
                    WidgetBridge.publish(pair: pair)
                }
            }
            .font(.system(size: 13))
        }
        .navigationTitle("ウィジェット")
        .navigationBarTitleDisplayMode(.inline)
        .errorAlert($errorMessage)
        .task {
            // The widget may still be drawing; look again for a while.
            while !Task.isCancelled {
                log = WidgetLog.read()
                placed = (try? await WidgetCenter.shared.currentConfigurations().count) ?? 0
                try? await Task.sleep(for: .seconds(2))
            }
        }
        .onAppear {
            reachesWidget = SharedStore.reachesWidget
            registered = Self.current
        }
        .onChange(of: picks) { _, items in
            guard !items.isEmpty else { return }
            picks = []
            Task { await register(items) }
        }
    }

    private static var current: [TransparentBackground.Size] {
        TransparentBackground.Size.allCases.filter { TransparentBackground.image($0) != nil }
    }

    private func refresh() {
        registered = Self.current
        WidgetCenter.shared.reloadAllTimelines()
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(number)")
                .font(.system(size: 15, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(Color.brand)
            Text(text).font(.system(size: 15))
        }
    }

    private func register(_ items: [PhotosPickerItem]) async {
        working = true
        message = nil
        defer { working = false }
        do {
            guard items.count == 2 else { throw AppError(message: "スクリーンショットを2枚選んでください。") }
            var shots: [Data] = []
            for item in items {
                guard let data = try await item.loadTransferable(type: Data.self) else {
                    throw AppError(message: "画像を読み込めませんでした。")
                }
                shots.append(data)
            }
            let size = try await Task.detached { [shots] in try Self.crop(shots) }.value
            refresh()
            message = "\(size.label)の背景を登録しました"
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Finds the marker in one screenshot and cuts the same place out of the other. Either order works.
    private nonisolated static func crop(_ shots: [Data]) throws -> TransparentBackground.Size {
        let images = shots.compactMap { UIImage(data: $0)?.cgImage }
        guard images.count == 2 else { throw AppError(message: "画像を読み込めませんでした。") }
        guard images[0].width == images[1].width, images[0].height == images[1].height else {
            throw AppError(message: "2枚の大きさが違います。同じiPhoneで撮った、加工していないスクリーンショットを選んでください。")
        }
        let rects = images.map(TransparentBackground.markerRect)
        let rect: CGRect
        let blank: CGImage
        switch (rects[0], rects[1]) {
        case (let found?, nil): (rect, blank) = (found, images[1])
        case (nil, let found?): (rect, blank) = (found, images[0])
        case (nil, nil): throw AppError(message: "ピンク色のウィジェットが見つかりませんでした。")
        default: throw AppError(message: "2枚ともピンク色のウィジェットが写っています。1枚は何もないページを撮ってください。")
        }
        guard let piece = blank.cropping(to: rect) else { throw AppError(message: "画像を切り取れませんでした。") }
        let size: TransparentBackground.Size = rect.width > rect.height * 1.4 ? .medium : .large
        try TransparentBackground.save(piece, for: size)
        return size
    }
}
