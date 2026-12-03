import AVFoundation
import AVKit
import Combine
import Foundation
import Observation
import SwiftData
import UIKit

/// Состояние плеера: загрузка потоков, воспроизведение, прогресс, автопереход.
@Observable
final class PlayerModel {
    let source: any AnimeSource
    let anime: MangaSummary
    let episodes: [Episode]

    private(set) var index: Int
    private(set) var streamSet: StreamSet?
    private(set) var currentStream: VideoStream?
    private(set) var currentTime: Double = 0
    private(set) var duration: Double = 0
    private(set) var isPlaying = false
    private(set) var isBuffering = true
    private(set) var isLoadingStreams = false
    private(set) var errorText: String?
    /// Субтитры выбранного варианта и их видимость
    private(set) var subtitleCues: [SubtitleCue] = []
    private(set) var subtitlesEnabled = AppSettings.animeSubtitles

    func toggleSubtitles() {
        subtitlesEnabled.toggle()
        AppSettings.setAnimeSubtitles(subtitlesEnabled)
    }
    var currentSubtitle: String? {
        guard subtitlesEnabled, !subtitleCues.isEmpty else { return nil }
        return WebVTT.text(at: currentTime, in: subtitleCues)
    }
    /// Показывать «Следующая серия через N» в конце.
    private(set) var autoNextCountdown: Int?

    let player = AVPlayer()
    @ObservationIgnored weak var pipController: AVPictureInPictureController?
    @ObservationIgnored var context: ModelContext?

    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var cancellables = Set<AnyCancellable>()
    @ObservationIgnored private var itemCancellables = Set<AnyCancellable>()
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var countdownTask: Task<Void, Never>?
    @ObservationIgnored private var lastSavedAt = Date.distantPast
    @ObservationIgnored private var skippedOpeningFor: String?
    @ObservationIgnored private var subtitlesTask: Task<Void, Never>?

    var episode: Episode { episodes[index] }
    var hasNext: Bool { index + 1 < episodes.count }
    var hasPrevious: Bool { index > 0 }

    var isInOpening: Bool { streamSet?.opening?.contains(currentTime) == true }
    var isInEnding: Bool { streamSet?.ending?.contains(currentTime) == true }

    init(source: any AnimeSource, anime: MangaSummary, episodes: [Episode], startIndex: Int) {
        self.source = source
        self.anime = anime
        self.episodes = episodes
        self.index = min(max(startIndex, 0), max(episodes.count - 1, 0))

        player.allowsExternalPlayback = true
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main
        ) { [weak self] time in
            self?.tick(time.seconds)
        }
        player.publisher(for: \.timeControlStatus)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] status in
                self?.isPlaying = status == .playing
                self?.isBuffering = status == .waitingToPlayAtSpecifiedRate
            }
            .store(in: &cancellables)
    }

    deinit {
        if let timeObserver { player.removeTimeObserver(timeObserver) }
    }

    // MARK: - Жизненный цикл

    func start() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback)
        try? session.setActive(true)
        UIApplication.shared.isIdleTimerDisabled = true
        load(index: index, quality: AppSettings.animeQuality)
    }

    func stop() {
        saveProgress(force: true)
        loadTask?.cancel()
        countdownTask?.cancel()
        subtitlesTask?.cancel()
        player.pause()
        player.replaceCurrentItem(with: nil)
        UIApplication.shared.isIdleTimerDisabled = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    // MARK: - Загрузка

    func load(index newIndex: Int, quality: String?, resumeAt: Double? = nil, variant: String? = nil) {
        guard episodes.indices.contains(newIndex) else { return }
        if newIndex != index { saveProgress(force: true) }
        index = newIndex
        loadTask?.cancel()
        cancelAutoNext()
        errorText = nil
        isLoadingStreams = true
        isBuffering = true
        currentTime = 0
        duration = episode.duration ?? 0
        player.pause()
        subtitlesTask?.cancel()
        subtitleCues = []

        let episode = self.episode
        loadTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let set = try await self.source.streams(for: episode, variant: variant)
                guard !Task.isCancelled, self.episode.id == episode.id else { return }
                self.streamSet = set
                self.loadSubtitles(set.subtitlesURL)
                guard let stream = set.preferred(quality) else { throw AnimeError.noStreams }
                let start = resumeAt ?? self.resumePosition(for: episode)
                self.play(stream, at: start)
            } catch {
                guard !Task.isCancelled, !isCancellation(error) else { return }
                self.errorText = error.localizedDescription
                self.isBuffering = false
            }
            self.isLoadingStreams = false
        }
    }

    func retry() {
        load(index: index, quality: currentStream?.quality ?? AppSettings.animeQuality,
             resumeAt: currentTime > 0 ? currentTime : nil, variant: streamSet?.variantID)
    }

    /// Смена озвучки/субтитров: запоминаем выбор для следующих серий и продолжаем с того же места.
    func selectVariant(_ variant: StreamVariant) {
        guard variant.id != streamSet?.variantID else { return }
        AppSettings.setPreferredVariant(variant.title, sourceID: source.id)
        load(index: index, quality: currentStream?.quality, resumeAt: currentTime, variant: variant.id)
    }

    private func loadSubtitles(_ url: URL?) {
        guard let url else { return }
        subtitlesTask = Task { @MainActor [weak self] in
            guard let data = try? await HTTPClient.shared.data(from: url), !Task.isCancelled else { return }
            let text = String(decoding: data, as: UTF8.self)
            self?.subtitleCues = WebVTT.parse(text)
        }
    }

    private func resumePosition(for episode: Episode) -> Double {
        guard let context, let saved = WatchStore.progress(forEpisodeKey: episode.key, in: context) else { return 0 }
        if saved.isWatched || WatchStore.isFinished(position: saved.position, duration: saved.duration) { return 0 }
        return saved.position > 5 ? saved.position - 3 : 0
    }

    private func play(_ stream: VideoStream, at position: Double) {
        currentStream = stream
        var options: [String: Any] = [:]
        if !stream.headers.isEmpty { options["AVURLAssetHTTPHeaderFieldsKey"] = stream.headers }
        let asset = AVURLAsset(url: stream.url, options: options)
        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = 30

        itemCancellables.removeAll()
        item.publisher(for: \.status)
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak item] status in
                guard let self, status == .failed else { return }
                let message = item?.error?.localizedDescription ?? "неизвестная ошибка"
                self.errorText = "Не удалось воспроизвести видео: \(message)"
                self.isBuffering = false
            }
            .store(in: &itemCancellables)
        NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime, object: item)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.didFinish() }
            .store(in: &itemCancellables)

        player.replaceCurrentItem(with: item)
        if position > 0 {
            player.seek(to: CMTime(seconds: position, preferredTimescale: 600),
                        toleranceBefore: .zero, toleranceAfter: .zero)
            currentTime = position
        }
        player.play()
    }

    // MARK: - Управление

    func togglePlay() {
        if isPlaying { player.pause() } else {
            if duration > 0, currentTime >= duration - 0.5 { seek(to: 0) }
            player.play()
        }
    }

    func seek(to seconds: Double) {
        let upper = duration > 0 ? duration : seconds
        let target = min(max(seconds, 0), upper)
        currentTime = target
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600),
                    toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func skip(_ delta: Double) { seek(to: currentTime + delta) }

    func skipOpening() {
        guard let opening = streamSet?.opening else { return }
        seek(to: opening.stop)
    }

    func switchQuality(_ stream: VideoStream) {
        guard stream != currentStream else { return }
        AppSettings.animeQuality = stream.quality
        let position = currentTime
        let wasPlaying = isPlaying || isBuffering
        play(stream, at: position)
        if !wasPlaying { player.pause() }
    }

    func next() {
        guard hasNext else { return }
        markWatched()
        load(index: index + 1, quality: currentStream?.quality, resumeAt: 0)
    }

    func previous() {
        guard hasPrevious else { return }
        load(index: index - 1, quality: currentStream?.quality, resumeAt: 0)
    }

    func togglePiP() {
        guard let pip = pipController else { return }
        if pip.isPictureInPictureActive { pip.stopPictureInPicture() } else { pip.startPictureInPicture() }
    }

    func cancelAutoNext() {
        countdownTask?.cancel()
        countdownTask = nil
        autoNextCountdown = nil
    }

    // MARK: - Прогресс

    private func tick(_ seconds: Double) {
        guard seconds.isFinite else { return }
        currentTime = seconds
        if let itemDuration = player.currentItem?.duration.seconds, itemDuration.isFinite, itemDuration > 0 {
            duration = itemDuration
        }
        if AppSettings.animeAutoSkip, isPlaying, let opening = streamSet?.opening, opening.contains(seconds),
           skippedOpeningFor != episode.id {
            skippedOpeningFor = episode.id
            seek(to: opening.stop)
        }
        saveProgress(force: false)
    }

    private func saveProgress(force: Bool) {
        guard let context, currentTime > 1 || force else { return }
        guard force || Date().timeIntervalSince(lastSavedAt) >= 5 else { return }
        guard currentTime > 0 else { return }
        lastSavedAt = Date()
        WatchStore.save(position: currentTime, duration: duration, anime: anime, episode: episode, in: context)
    }

    private func markWatched() {
        guard let context else { return }
        WatchStore.setWatched(true, anime: anime, episode: episode, in: context)
    }

    private func didFinish() {
        markWatched()
        guard hasNext, AppSettings.animeAutoNext else { return }
        countdownTask?.cancel()
        countdownTask = Task { @MainActor [weak self] in
            for remaining in stride(from: 5, through: 1, by: -1) {
                self?.autoNextCountdown = remaining
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if Task.isCancelled { return }
            }
            self?.autoNextCountdown = nil
            self?.next()
        }
    }
}
