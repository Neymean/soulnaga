import SwiftUI

struct ExtensionsView: View {
    @State private var manager = ExtensionManager.shared
    @State private var showAddRepository = false
    @State private var repositoryInput = ""
    @State private var busyID: String?
    @State private var message: String?

    private var notInstalled: [AvailableExtension] {
        manager.available.filter { manager.installedManifest(id: $0.manifest.id) == nil }
    }

    private var updates: [AvailableExtension] {
        manager.available.filter { manager.hasUpdate($0) }
    }

    var body: some View {
        List {
            Section("Установленные") {
                if manager.installed.isEmpty {
                    Text("Нет установленных расширений").foregroundStyle(.secondary)
                }
                ForEach(manager.installed) { manifest in
                    ExtensionRow(manifest: manifest,
                                 error: SourceRegistry.shared.loadErrors[manifest.id])
                        .swipeActions {
                            Button(role: .destructive) {
                                manager.uninstall(id: manifest.id)
                                SourceRegistry.shared.reload()
                            } label: {
                                Label("Удалить", systemImage: "trash")
                            }
                        }
                }
            }

            if !updates.isEmpty {
                Section("Обновления") {
                    ForEach(updates) { item in
                        availableRow(item, actionTitle: "Обновить")
                    }
                }
            }

            if !manager.repositories.isEmpty {
                Section("Доступные") {
                    if manager.isRefreshing && manager.available.isEmpty {
                        ProgressView()
                    } else if notInstalled.isEmpty {
                        Text("Всё уже установлено").foregroundStyle(.secondary)
                    }
                    ForEach(notInstalled) { item in
                        availableRow(item, actionTitle: "Установить")
                    }
                }
            }

            Section {
                ForEach(manager.repositories, id: \.self) { repo in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(repo).font(.caption).lineLimit(2)
                        if let error = manager.repositoryErrors[repo] {
                            Text(error).font(.caption2).foregroundStyle(.red)
                        }
                    }
                    .swipeActions {
                        Button(role: .destructive) {
                            manager.removeRepository(repo)
                            Task { await manager.refreshAvailable() }
                        } label: {
                            Label("Удалить", systemImage: "trash")
                        }
                    }
                }
                Button {
                    repositoryInput = ""
                    showAddRepository = true
                } label: {
                    Label("Добавить репозиторий", systemImage: "plus")
                }
            } header: {
                Text("Репозитории")
            } footer: {
                Text("Репозиторий — ссылка на index.json со списком расширений. Расширения выполняются в изолированной среде и имеют доступ только к сети. Ставьте их только из источников, которым доверяете.")
            }
        }
        .scrollContentBackground(.hidden)
        .themedBackground()
        .navigationTitle("Расширения")
        .task { await manager.refreshAvailable() }
        .refreshable { await manager.refreshAvailable() }
        .alert("Новый репозиторий", isPresented: $showAddRepository) {
            TextField("https://…/index.json", text: $repositoryInput)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
            Button("Добавить") {
                if manager.addRepository(repositoryInput) {
                    Task { await manager.refreshAvailable() }
                } else {
                    message = "Некорректная ссылка. Нужен https-адрес index.json."
                }
            }
            Button("Отмена", role: .cancel) {}
        }
        .alert("Расширения", isPresented: Binding(
            get: { message != nil },
            set: { if !$0 { message = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(message ?? "")
        }
    }

    private func availableRow(_ item: AvailableExtension, actionTitle: String) -> some View {
        HStack {
            ExtensionRow(manifest: item.manifest, error: nil, repository: item.repositoryName)
            Spacer()
            if busyID == item.id {
                ProgressView()
            } else {
                Button(actionTitle) { install(item) }
                    .buttonStyle(.bordered)
                    .disabled(busyID != nil)
            }
        }
    }

    private func install(_ item: AvailableExtension) {
        busyID = item.id
        Task {
            do {
                try await manager.install(item)
                SourceRegistry.shared.reload()
            } catch {
                message = "Не удалось установить «\(item.manifest.name)»: \(error.localizedDescription)"
            }
            busyID = nil
        }
    }
}

private struct ExtensionRow: View {
    let manifest: ExtensionManifest
    let error: String?
    var repository: String?

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: manifest.icon ?? "puzzlepiece.extension")
                .font(.title3)
                .frame(width: 28)
                .foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(manifest.name)
                    if manifest.nsfw == true {
                        Text("18+")
                            .font(.caption2.bold())
                            .padding(.horizontal, 4)
                            .background(Capsule().fill(.red.opacity(0.2)))
                    }
                }
                Text([manifest.lang.uppercased(), "v\(manifest.version)", repository]
                        .compactMap { $0 }
                        .joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let error {
                    Text(error).font(.caption2).foregroundStyle(.red)
                }
            }
        }
    }
}
