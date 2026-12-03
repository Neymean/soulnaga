import SwiftUI
import UIKit

/// Фирменные цвета и общие размеры.
enum Theme {
    /// Основной акцент — малиново-розовый.
    static let accent = Color(red: 1.0, green: 0.30, blue: 0.48)
    /// Второй цвет градиента — тёплый оранжевый.
    static let accent2 = Color(red: 1.0, green: 0.62, blue: 0.30)
    /// Фиолетовый — для аниме-акцентов.
    static let violet = Color(red: 0.56, green: 0.36, blue: 1.0)

    static let gradient = LinearGradient(colors: [accent, accent2], startPoint: .topLeading, endPoint: .bottomTrailing)
    static let animeGradient = LinearGradient(colors: [violet, accent], startPoint: .topLeading, endPoint: .bottomTrailing)

    /// Фон экранов (почти чёрный с лёгким фиолетовым оттенком в тёмной теме).
    static let background = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.04, green: 0.035, blue: 0.06, alpha: 1)
            : UIColor.systemGroupedBackground
    })

    /// Фон карточек и плашек.
    static let surface = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.10, green: 0.09, blue: 0.13, alpha: 1)
            : UIColor.secondarySystemGroupedBackground
    })

    static let surfaceHighlight = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.16, green: 0.145, blue: 0.20, alpha: 1)
            : UIColor.tertiarySystemGroupedBackground
    })

    static let coverRadius: CGFloat = 12
    static let cardRadius: CGFloat = 16
}

enum AppAppearance: String, CaseIterable, Identifiable {
    case dark, system, light

    var id: String { rawValue }

    var title: String {
        switch self {
        case .dark: return "Тёмная"
        case .system: return "Как в системе"
        case .light: return "Светлая"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .dark: return .dark
        case .light: return .light
        case .system: return nil
        }
    }
}

/// Разновидность контента — от неё зависят подписи и акцентный цвет.
enum ContentKind: String, CaseIterable, Identifiable, Hashable {
    case manga, anime

    var id: String { rawValue }

    var title: String { self == .manga ? "Манга" : "Аниме" }
    var icon: String { self == .manga ? "book.pages" : "play.tv" }
    var gradient: LinearGradient { self == .manga ? Theme.gradient : Theme.animeGradient }
}

// MARK: - Кнопки

/// Главная кнопка с градиентом («Читать», «Смотреть»).
struct PrimaryButtonStyle: ButtonStyle {
    var gradient: LinearGradient = Theme.gradient
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(.white)
            .padding(.vertical, 14)
            .padding(.horizontal, 18)
            .frame(maxWidth: .infinity)
            .background(gradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .opacity(isEnabled ? 1 : 0.45)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(duration: 0.2), value: configuration.isPressed)
    }
}

/// Второстепенная кнопка-плашка.
struct SecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(.primary)
            .padding(.vertical, 14)
            .padding(.horizontal, 16)
            .background(Theme.surfaceHighlight, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(duration: 0.2), value: configuration.isPressed)
    }
}

/// Лёгкое «нажатие» для карточек.
struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.spring(duration: 0.2), value: configuration.isPressed)
    }
}

// MARK: - Мелкие компоненты

/// Заголовок секции: «Популярное · Desu      Все ›».
struct SectionHeader<Trailing: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.title3.bold())
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            trailing()
        }
        .padding(.horizontal, 16)
    }
}

extension SectionHeader where Trailing == EmptyView {
    init(title: String, subtitle: String? = nil) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = { EmptyView() }
    }
}

/// Ссылка «Все ›» в заголовке секции.
struct SeeAllLabel: View {
    var body: some View {
        HStack(spacing: 2) {
            Text("Все")
            Image(systemName: "chevron.right").font(.caption.weight(.bold))
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(Theme.accent)
    }
}

/// Плашка-тег.
struct Chip: View {
    let text: String
    var systemImage: String?
    var prominent = false

    var body: some View {
        HStack(spacing: 4) {
            if let systemImage { Image(systemName: systemImage) }
            Text(text)
        }
        .font(.caption.weight(.medium))
        .lineLimit(1)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .foregroundStyle(prominent ? Color.white : Color.primary.opacity(0.85))
        .background {
            if prominent {
                Capsule().fill(Theme.gradient)
            } else {
                Capsule().fill(Theme.surfaceHighlight)
            }
        }
    }
}

/// Переливающаяся заглушка на время загрузки.
struct Shimmer: ViewModifier {
    @State private var phase: CGFloat = -1

    func body(content: Content) -> some View {
        content
            .overlay {
                GeometryReader { geo in
                    LinearGradient(colors: [.clear, .white.opacity(0.08), .clear],
                                   startPoint: .leading, endPoint: .trailing)
                        .frame(width: geo.size.width * 0.8)
                        .offset(x: phase * geo.size.width * 1.6)
                }
                .clipped()
            }
            .onAppear {
                withAnimation(.linear(duration: 1.3).repeatForever(autoreverses: false)) {
                    phase = 1
                }
            }
    }
}

extension View {
    func shimmering() -> some View { modifier(Shimmer()) }

    /// Фон экрана в фирменном цвете.
    func themedBackground() -> some View {
        background(Theme.background.ignoresSafeArea())
    }
}

/// Красивое пустое состояние.
struct EmptyStateView<Actions: View>: View {
    let systemImage: String
    let title: String
    var message: String?
    var gradient: LinearGradient = Theme.gradient
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(gradient)
                    .opacity(0.18)
                    .frame(width: 96, height: 96)
                Image(systemName: systemImage)
                    .font(.system(size: 38, weight: .semibold))
                    .foregroundStyle(gradient)
            }
            Text(title)
                .font(.title3.bold())
                .multilineTextAlignment(.center)
            if let message, !message.isEmpty {
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            actions()
                .padding(.top, 4)
        }
        .padding(32)
        .frame(maxWidth: 420)
    }
}

extension EmptyStateView where Actions == EmptyView {
    init(systemImage: String, title: String, message: String? = nil, gradient: LinearGradient = Theme.gradient) {
        self.systemImage = systemImage
        self.title = title
        self.message = message
        self.gradient = gradient
        self.actions = { EmptyView() }
    }
}
