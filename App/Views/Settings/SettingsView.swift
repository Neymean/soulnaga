import SwiftUI

struct SettingsView: View {
    @AppStorage(AppSettings.Key.readerMode) private var readerMode = ReaderMode.paged.rawValue
    @AppStorage(AppSettings.Key.readerRTL) private var rtl = false
    @AppStorage(AppSettings.Key.languages) private var languagesRaw = AppSettings.defaultLanguages
    @AppStorage(AppSettings.Key.dataSaver) private var dataSaver = false
    @AppStorage(AppSettings.Key.showAdult) private var showAdult = false
    @AppStorage(AppSettings.Key.animeAutoNext) private var animeAutoNext = true
    @AppStorage(AppSettings.Key.animeAutoSkip) private var animeAutoSkip = false
    @AppStorage(AppSettings.Key.appearance) private var appearanceRaw = AppAppearance.dark.rawValue

    @State private var cacheSize: Int = 0

    private var appVersion: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Image("AppIconPreview")
                        .resizable()
                        .frame(width: 56, height: 56)
                        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("SoulNaga")
                            .font(.title3.bold())
                        Text("Манга и аниме в одном месте · \(appVersion)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)

                NavigationLink(value: ExtensionsRoute()) {
                    Label("Расширения", systemImage: "puzzlepiece.extension")
                }
            }

            Section("Оформление") {
                Picker("Тема", selection: $appearanceRaw) {
                    ForEach(AppAppearance.allCases) { Text($0.title).tag($0.rawValue) }
                }
            }

            Section("Читалка") {
                Picker("Режим по умолчанию", selection: $readerMode) {
                    ForEach(ReaderMode.allCases) { Text($0.title).tag($0.rawValue) }
                }
                Toggle("Справа налево (японская манга)", isOn: $rtl)
            }

            Section {
                Toggle("Автоматически следующая серия", isOn: $animeAutoNext)
                Toggle("Пропускать опенинг сам", isOn: $animeAutoSkip)
            } header: {
                Text("Плеер")
            } footer: {
                Text("Опенинги пропускаются, если источник знает их тайминги (например AniLiberty).")
            }

            Section {
                ForEach(AppSettings.availableLanguages, id: \.code) { language in
                    Toggle(language.name, isOn: languageBinding(language.code))
                }
            } header: {
                Text("Языки глав")
            } footer: {
                Text("Используется расширениями, которые поддерживают несколько языков (например MangaDex). Если ничего не выбрано — главы на всех языках.")
            }

            Section("Онлайн-источники") {
                Toggle("Экономия трафика", isOn: $dataSaver)
                Toggle("Показывать 18+", isOn: $showAdult)
            }

            Section {
                LabeledContent("Кэш изображений",
                               value: ByteCountFormatter.string(fromByteCount: Int64(cacheSize), countStyle: .file))
                Button("Очистить кэш", role: .destructive) {
                    HTTPClient.shared.cache.removeAllCachedResponses()
                    ImagePipeline.shared.clear()
                    LocalSource.shared.clearExtractedCache()
                    refreshCacheSize()
                }
            } header: {
                Text("Хранилище")
            }

            Section {
                LabeledContent("Версия", value: appVersion)
                Link("MangaDex", destination: URL(string: "https://mangadex.org")!)
            } header: {
                Text("О приложении")
            } footer: {
                Text("SoulNaga — читалка манги и плеер аниме. Онлайн-контент предоставляют сайты-источники и команды переводчиков; приложение не хранит и не распространяет его.")
            }
        }
        .scrollContentBackground(.hidden)
        .themedBackground()
        .navigationTitle("Настройки")
        .onAppear(perform: refreshCacheSize)
    }

    private func refreshCacheSize() {
        cacheSize = HTTPClient.shared.cache.currentDiskUsage
    }

    private func languageBinding(_ code: String) -> Binding<Bool> {
        Binding(
            get: { AppSettings.parseLanguages(languagesRaw).contains(code) },
            set: { enabled in
                var codes = AppSettings.parseLanguages(languagesRaw).filter { $0 != code }
                if enabled { codes.append(code) }
                languagesRaw = codes.joined(separator: ",")
            }
        )
    }
}
