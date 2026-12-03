import AVKit
import SwiftUI

/// Полноэкранный плеер серий.
struct PlayerView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @State private var model: PlayerModel
    @State private var controlsVisible = true
    @State private var hideTask: Task<Void, Never>?
    @State private var scrubValue: Double?
    @State private var showEpisodes = false

    init(source: any AnimeSource, anime: MangaSummary, episodes: [Episode], startIndex: Int) {
        _model = State(initialValue: PlayerModel(source: source, anime: anime, episodes: episodes, startIndex: startIndex))
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            VideoSurface(model: model)
                .ignoresSafeArea()

            // Жесты: одиночный тап — панель, двойной слева/справа — ±10 с.
            HStack(spacing: 0) {
                gestureZone(delta: -10)
                gestureZone(delta: 10)
            }
            .ignoresSafeArea()

            if model.isBuffering || model.isLoadingStreams, model.errorText == nil {
                ProgressView()
                    .controlSize(.large)
                    .tint(.white)
                    .allowsHitTesting(false)
            }

            if let subtitle = model.currentSubtitle, model.errorText == nil {
                SubtitleOverlay(text: subtitle, raised: controlsVisible)
            }

            if let error = model.errorText {
                errorView(error)
            } else if controlsVisible {
                controls
                    .transition(.opacity)
            }

            floatingButtons
        }
        .statusBarHidden(!controlsVisible)
        .persistentSystemOverlays(.hidden)
        .preferredColorScheme(.dark)
        .onAppear {
            model.context = context
            model.start()
            scheduleHide()
        }
        .onDisappear {
            hideTask?.cancel()
            model.stop()
        }
        .onChange(of: model.isPlaying) { _, playing in
            if playing { scheduleHide() } else { showControls(autoHide: false) }
        }
        .sheet(isPresented: $showEpisodes) {
            episodeList
                .presentationDetents([.medium, .large])
        }
    }

    // MARK: - Панель

    private var controls: some View {
        ZStack {
            LinearGradient(colors: [.black.opacity(0.7), .clear, .clear, .black.opacity(0.75)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
                .allowsHitTesting(false)

            VStack {
                topBar
                Spacer()
                bottomBar
            }
            .padding(.horizontal)
            .padding(.vertical, 8)

            centerButtons
        }
        .foregroundStyle(.white)
    }

    private var topBar: some View {
        HStack(spacing: 2) {
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.title3.weight(.semibold))
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("Закрыть")

            VStack(alignment: .leading, spacing: 2) {
                Text(model.anime.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text(model.episode.displayTitle)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.75))
                    .lineLimit(1)
            }
            Spacer()

            Button { showEpisodes = true } label: {
                Image(systemName: "list.bullet")
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("Список серий")

            if let variants = model.streamSet?.variants, variants.count > 1 {
                variantMenu(variants)
            }

            if model.streamSet?.subtitlesURL != nil {
                Button { model.toggleSubtitles() } label: {
                    Image(systemName: model.subtitlesEnabled ? "captions.bubble.fill" : "captions.bubble")
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel(model.subtitlesEnabled ? "Скрыть субтитры" : "Показать субтитры")
            }

            qualityMenu

            if AVPictureInPictureController.isPictureInPictureSupported() {
                Button { model.togglePiP() } label: {
                    Image(systemName: "pip.enter")
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("Картинка в картинке")
            }

            AirPlayButton()
                .frame(width: 44, height: 44)
        }
    }

    private func variantMenu(_ variants: [StreamVariant]) -> some View {
        Menu {
            ForEach(variants) { variant in
                Button {
                    model.selectVariant(variant)
                } label: {
                    if variant.id == model.streamSet?.variantID {
                        Label(variant.title, systemImage: "checkmark")
                    } else {
                        Text(variant.title)
                    }
                }
            }
        } label: {
            Image(systemName: "waveform")
                .frame(width: 44, height: 44)
        }
        .accessibilityLabel("Озвучка и субтитры")
    }

    private var qualityMenu: some View {
        Menu {
            if let streams = model.streamSet?.streams {
                ForEach(streams) { stream in
                    Button {
                        model.switchQuality(stream)
                        scheduleHide()
                    } label: {
                        if stream == model.currentStream {
                            Label(stream.quality, systemImage: "checkmark")
                        } else {
                            Text(stream.quality)
                        }
                    }
                }
            }
        } label: {
            Text(model.currentStream?.quality ?? "—")
                .font(.caption.weight(.bold))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(.white.opacity(0.8), lineWidth: 1))
                .frame(height: 44)
        }
        .accessibilityLabel("Качество")
    }

    private var centerButtons: some View {
        HStack(spacing: 48) {
            Button { model.previous(); scheduleHide() } label: {
                Image(systemName: "backward.end.fill").font(.title2)
            }
            .disabled(!model.hasPrevious)
            .opacity(model.hasPrevious ? 1 : 0.3)

            Button { model.skip(-10); scheduleHide() } label: {
                Image(systemName: "gobackward.10").font(.title)
            }

            Button { model.togglePlay(); scheduleHide() } label: {
                Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 44))
                    .frame(width: 64, height: 64)
            }
            .opacity(model.isBuffering && !model.isPlaying ? 0 : 1)

            Button { model.skip(10); scheduleHide() } label: {
                Image(systemName: "goforward.10").font(.title)
            }

            Button { model.next(); scheduleHide() } label: {
                Image(systemName: "forward.end.fill").font(.title2)
            }
            .disabled(!model.hasNext)
            .opacity(model.hasNext ? 1 : 0.3)
        }
        .foregroundStyle(.white)
    }

    private var bottomBar: some View {
        let shown = scrubValue ?? model.currentTime
        let upper = max(model.duration, 1)
        return VStack(spacing: 4) {
            Slider(value: Binding(get: { min(shown, upper) }, set: { scrubValue = $0 }),
                   in: 0...upper,
                   onEditingChanged: { editing in
                if editing {
                    hideTask?.cancel()
                } else {
                    if let value = scrubValue { model.seek(to: value) }
                    scrubValue = nil
                    scheduleHide()
                }
            })
            .tint(.white)
            HStack {
                Text(DurationFormat.clock(shown))
                Spacer()
                Text("-" + DurationFormat.clock(max(model.duration - shown, 0)))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.white.opacity(0.85))
        }
    }

    // MARK: - Кнопки поверх видео

    private var floatingButtons: some View {
        VStack {
            Spacer()
            HStack {
                Spacer()
                if let countdown = model.autoNextCountdown {
                    HStack(spacing: 8) {
                        Button("Отмена") { model.cancelAutoNext() }
                            .buttonStyle(.bordered)
                        Button { model.cancelAutoNext(); model.next() } label: {
                            Label("Следующая через \(countdown)", systemImage: "forward.end.fill")
                        }
                        .buttonStyle(.borderedProminent)
                    }
                } else if model.isInOpening {
                    Button { model.skipOpening() } label: {
                        Label("Пропустить опенинг", systemImage: "forward.fill")
                    }
                    .buttonStyle(.borderedProminent)
                } else if model.isInEnding && model.hasNext {
                    Button { model.next() } label: {
                        Label("Следующая серия", systemImage: "forward.end.fill")
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .tint(.white)
            .foregroundStyle(.black)
            .padding(.horizontal)
            .padding(.bottom, controlsVisible ? 90 : 24)
        }
        .animation(.easeInOut(duration: 0.2), value: controlsVisible)
    }

    private func errorView(_ message: String) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "exclamationmark.triangle")
                .font(.largeTitle)
            Text(message)
                .multilineTextAlignment(.center)
            HStack {
                Button("Закрыть") { dismiss() }
                    .buttonStyle(.bordered)
                Button("Повторить") { model.retry() }
                    .buttonStyle(.borderedProminent)
            }
        }
        .foregroundStyle(.white)
        .padding(32)
    }

    private var episodeList: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                List(Array(model.episodes.enumerated()), id: \.element.id) { offset, episode in
                    Button {
                        showEpisodes = false
                        model.load(index: offset, quality: model.currentStream?.quality)
                    } label: {
                        HStack {
                            Text(episode.displayTitle)
                                .foregroundStyle(.primary)
                            Spacer()
                            if offset == model.index {
                                Image(systemName: "speaker.wave.2.fill")
                                    .foregroundStyle(.tint)
                            }
                        }
                    }
                    .id(episode.id)
                }
                .onAppear { proxy.scrollTo(model.episode.id, anchor: .center) }
            }
            .navigationTitle("Серии")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    // MARK: - Жесты и автоскрытие

    private func gestureZone(delta: Double) -> some View {
        Color.clear
            .contentShape(Rectangle())
            .onTapGesture(count: 2) {
                model.skip(delta)
            }
            .onTapGesture {
                if controlsVisible {
                    withAnimation { controlsVisible = false }
                } else {
                    showControls(autoHide: true)
                }
            }
    }

    private func showControls(autoHide: Bool) {
        withAnimation { controlsVisible = true }
        if autoHide { scheduleHide() } else { hideTask?.cancel() }
    }

    private func scheduleHide() {
        hideTask?.cancel()
        hideTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            guard !Task.isCancelled, model.isPlaying, scrubValue == nil else { return }
            withAnimation { controlsVisible = false }
        }
    }
}

private struct SubtitleOverlay: View {
    let text: String
    let raised: Bool

    var body: some View {
        VStack {
            Spacer()
            Text(text)
                .font(.system(size: 18, weight: .semibold))
                .multilineTextAlignment(.center)
                .foregroundStyle(.white)
                .shadow(color: .black, radius: 2)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 6))
                .padding(.horizontal, 24)
                .padding(.bottom, raised ? 100 : 28)
        }
        .allowsHitTesting(false)
        .animation(.easeInOut(duration: 0.2), value: raised)
    }
}

// MARK: - Видео-слой + PiP

private final class PlayerLayerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}

private struct VideoSurface: UIViewRepresentable {
    let model: PlayerModel

    func makeUIView(context: Context) -> PlayerLayerView {
        let view = PlayerLayerView()
        view.backgroundColor = .black
        view.playerLayer.player = model.player
        view.playerLayer.videoGravity = .resizeAspect
        if AVPictureInPictureController.isPictureInPictureSupported(),
           let pip = AVPictureInPictureController(playerLayer: view.playerLayer) {
            pip.canStartPictureInPictureAutomaticallyFromInline = true
            context.coordinator.pip = pip
            model.pipController = pip
        }
        return view
    }

    func updateUIView(_ uiView: PlayerLayerView, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        /// Держим сильную ссылку, иначе контроллер PiP сразу освободится.
        var pip: AVPictureInPictureController?
    }
}

private struct AirPlayButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = .white
        view.activeTintColor = .systemBlue
        view.prioritizesVideoDevices = true
        return view
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}
