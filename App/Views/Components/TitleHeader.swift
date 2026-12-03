import SwiftUI

/// Шапка страницы тайтла: размытый фон из обложки, обложка, название, мета, кнопки, описание и теги.
struct TitleHeader: View {
    let summary: MangaSummary
    let kind: ContentKind
    let sourceName: String
    var meta: [(icon: String, text: String)] = []
    let primaryTitle: String
    let primaryEnabled: Bool
    let primaryAction: () -> Void
    let inLibrary: Bool
    let toggleLibrary: () -> Void
    var description: AttributedString?
    var tags: [String] = []

    @State private var descriptionExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            ZStack(alignment: .bottom) {
                backdrop

                VStack(spacing: 14) {
                    CoverImage(url: summary.coverURL, sourceID: summary.sourceID, title: summary.title,
                               cornerRadius: 14, targetWidth: 500)
                        .frame(width: 150)
                        .shadow(color: .black.opacity(0.55), radius: 18, y: 10)

                    Text(summary.title)
                        .font(.title2.bold())
                        .multilineTextAlignment(.center)
                        .lineLimit(4)
                        .padding(.horizontal, 24)

                    metaRow
                }
                .padding(.top, 12)
            }

            HStack(spacing: 10) {
                Button(action: primaryAction) {
                    Label(primaryTitle, systemImage: kind == .manga ? "book.fill" : "play.fill")
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .buttonStyle(PrimaryButtonStyle(gradient: kind.gradient))
                .disabled(!primaryEnabled)

                Button(action: toggleLibrary) {
                    Image(systemName: inLibrary ? "heart.fill" : "heart")
                        .foregroundStyle(inLibrary ? AnyShapeStyle(Theme.gradient) : AnyShapeStyle(Color.primary))
                        .frame(width: 22)
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(SecondaryButtonStyle())
                .accessibilityLabel(inLibrary ? "Убрать из библиотеки" : "Добавить в библиотеку")
            }
            .padding(.horizontal, 16)

            if let description, !description.characters.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(description)
                        .font(.callout)
                        .foregroundStyle(Color.primary.opacity(0.85))
                        .lineLimit(descriptionExpanded ? nil : 4)
                    Text(descriptionExpanded ? "Свернуть" : "Подробнее")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(Theme.accent)
                }
                .contentShape(Rectangle())
                .onTapGesture { withAnimation(.easeInOut) { descriptionExpanded.toggle() } }
                .padding(.horizontal, 16)
            }

            if !tags.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(tags, id: \.self) { tag in
                            Chip(text: tag)
                        }
                    }
                    .padding(.horizontal, 16)
                }
                .scrollIndicators(.hidden)
            }
        }
        .padding(.bottom, 8)
    }

    private var backdrop: some View {
        GeometryReader { geo in
            RemoteImage(url: summary.coverURL, sourceID: summary.sourceID, targetWidth: 300)
                .frame(width: geo.size.width, height: geo.size.height)
                .blur(radius: 40)
                .opacity(0.65)
                .overlay(LinearGradient(colors: [Theme.background.opacity(0.1), Theme.background],
                                        startPoint: .top, endPoint: .bottom))
                .clipped()
        }
        .allowsHitTesting(false)
    }

    private var metaRow: some View {
        let items: [(icon: String, text: String)] = [(kind.icon, sourceName)] + meta
        return FlowLayout(spacing: 8, centered: true) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                Chip(text: item.text, systemImage: item.icon)
            }
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity)
    }
}
