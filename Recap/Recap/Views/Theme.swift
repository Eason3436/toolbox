import SwiftUI
import UIKit

/// 配色：色票取自設計師公開的配色系統（跟 EnRecall 同一批），淺色／深色各一套；陶土、港灣是使用者自己挑的 Coolors 色票（照原色）。
/// 大面積底色把彩度壓低，背景才不會黃黃的。顏色只在這個檔案出現，畫面一律用 `Theme.*`。
enum AppPalette: String, CaseIterable, Identifiable, Sendable {
    case system, nord, rosePine, everforest, flexoki, gruvbox, solarized, iceberg, melange, terracotta, harbor

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: "系統"
        case .nord: "Nord"
        case .rosePine: "Rosé Pine"
        case .everforest: "Everforest"
        case .flexoki: "Flexoki"
        case .gruvbox: "Gruvbox"
        case .solarized: "Solarized"
        case .iceberg: "Iceberg"
        case .melange: "Melange"
        case .terracotta: "陶土"
        case .harbor: "港灣"
        }
    }

    /// 顏色角色。hero 是錄音那塊深色卡片；lecture 是上課、rec 是錄音中與停止。
    struct Tokens: Sendable {
        var bg: UInt32, card: UInt32, sub: UInt32, track: UInt32
        var hero: UInt32, heroTile: UInt32, heroInk: UInt32, heroSub: UInt32
        var accent: UInt32, onAccent: UInt32, lecture: UInt32, rec: UInt32
    }

    var light: Tokens {
        switch self {
        case .system: Tokens(bg: 0xF2F2F7, card: 0xFFFFFF, sub: 0x55555E, track: 0xE6E6EB, hero: 0x121214, heroTile: 0x2C2C30, heroInk: 0xFFFFFF, heroSub: 0xA1A1AA, accent: 0x0F766E, onAccent: 0xFFFFFF, lecture: 0xE09A2B, rec: 0xDC2626)
        case .nord: Tokens(bg: 0xECEFF4, card: 0xF9FAFB, sub: 0x4C566A, track: 0xE5E9F0, hero: 0x2E3440, heroTile: 0x3B4252, heroInk: 0xECEFF4, heroSub: 0xD8DEE9, accent: 0x5E81AC, onAccent: 0xECEFF4, lecture: 0xD08770, rec: 0xBF616A)
        case .rosePine: Tokens(bg: 0xF8F5F2, card: 0xFFFCF8, sub: 0x6E6A86, track: 0xF2E9E1, hero: 0x232136, heroTile: 0x2A273F, heroInk: 0xE0DEF4, heroSub: 0x908CAA, accent: 0x286983, onAccent: 0xFFFAF3, lecture: 0xEA9D34, rec: 0xB4637A)
        case .everforest: Tokens(bg: 0xF4F3EE, card: 0xFDFCF8, sub: 0x5C6A72, track: 0xEAE8E0, hero: 0x2D353B, heroTile: 0x343F44, heroInk: 0xD3C6AA, heroSub: 0x9DA9A0, accent: 0x4F7A28, onAccent: 0xFDFCF8, lecture: 0xDFA000, rec: 0xE25D5D)
        case .flexoki: Tokens(bg: 0xF6F5F1, card: 0xFFFEFA, sub: 0x6F6E69, track: 0xE6E4D9, hero: 0x100F0F, heroTile: 0x282726, heroInk: 0xFFFCF0, heroSub: 0xB7B5AC, accent: 0x24837B, onAccent: 0xFFFCF0, lecture: 0xAD8301, rec: 0xAF3029)
        case .gruvbox: Tokens(bg: 0xF5F3EE, card: 0xFFFDF7, sub: 0x654735, track: 0xEAE6DC, hero: 0x282828, heroTile: 0x32302F, heroInk: 0xD4BE98, heroSub: 0xA89984, accent: 0x45707A, onAccent: 0xFBF1C7, lecture: 0xB47109, rec: 0xC14A4A)
        case .solarized: Tokens(bg: 0xF4F2EC, card: 0xFDFCF8, sub: 0x586E75, track: 0xEAE6DA, hero: 0x002B36, heroTile: 0x073642, heroInk: 0xEEE8D5, heroSub: 0x93A1A1, accent: 0x1A6BA5, onAccent: 0xFDF6E3, lecture: 0xB58900, rec: 0xDC322F)
        case .iceberg: Tokens(bg: 0xE8E9EC, card: 0xF4F5F7, sub: 0x5A5F76, track: 0xDCDFE7, hero: 0x161821, heroTile: 0x1E2132, heroInk: 0xC6C8D1, heroSub: 0x8389A3, accent: 0x2D539E, onAccent: 0xE8E9EC, lecture: 0xC57339, rec: 0xCC517A)
        case .melange: Tokens(bg: 0xF4F1EC, card: 0xFBF9F5, sub: 0x7D6658, track: 0xE9E1DB, hero: 0x292522, heroTile: 0x34302C, heroInk: 0xECE1D7, heroSub: 0xC1A78E, accent: 0x465AA4, onAccent: 0xF1F1F1, lecture: 0xA06D00, rec: 0xBF0021)
        case .terracotta: Tokens(bg: 0xF1F3F8, card: 0xFAFBFC, sub: 0x114B5F, track: 0xE7EAF3, hero: 0x114B5F, heroTile: 0x25596E, heroInk: 0xF1F3F8, heroSub: 0xB9C0DA, accent: 0x9D6B49, onAccent: 0xFFFFFF, lecture: 0xE8985E, rec: 0xE86A4E)
        case .harbor: Tokens(bg: 0xEEF4ED, card: 0xF8FBF8, sub: 0x45462A, track: 0xE1E8DF, hero: 0x101935, heroTile: 0x232C43, heroInk: 0xEEF4ED, heroSub: 0xCAD2C5, accent: 0x1E7688, onAccent: 0xEEF4ED, lecture: 0x726E34, rec: 0xC0392B)
        }
    }

    var dark: Tokens {
        switch self {
        case .system: Tokens(bg: 0x000000, card: 0x1C1C1E, sub: 0xA1A1A6, track: 0x2C2C2E, hero: 0x2C2C2E, heroTile: 0x3A3A3C, heroInk: 0xFFFFFF, heroSub: 0xA1A1A6, accent: 0x5EC8B4, onAccent: 0x00201B, lecture: 0xF5B041, rec: 0xFF453A)
        case .nord: Tokens(bg: 0x2E3440, card: 0x3B4252, sub: 0xD8DEE9, track: 0x434C5E, hero: 0x434C5E, heroTile: 0x4C566A, heroInk: 0xECEFF4, heroSub: 0xD8DEE9, accent: 0x88C0D0, onAccent: 0x2E3440, lecture: 0xEBCB8B, rec: 0xBF616A)
        case .rosePine: Tokens(bg: 0x191724, card: 0x1F1D2E, sub: 0x908CAA, track: 0x26233A, hero: 0x26233A, heroTile: 0x403D52, heroInk: 0xE0DEF4, heroSub: 0x908CAA, accent: 0x9CCFD8, onAccent: 0x191724, lecture: 0xF6C177, rec: 0xEB6F92)
        case .everforest: Tokens(bg: 0x2D353B, card: 0x343F44, sub: 0x9DA9A0, track: 0x3D484D, hero: 0x3D484D, heroTile: 0x475258, heroInk: 0xD3C6AA, heroSub: 0x9DA9A0, accent: 0xA7C080, onAccent: 0x2D353B, lecture: 0xDBBC7F, rec: 0xE67E80)
        case .flexoki: Tokens(bg: 0x100F0F, card: 0x1C1B1A, sub: 0x878580, track: 0x282726, hero: 0x282726, heroTile: 0x343331, heroInk: 0xCECDC3, heroSub: 0x878580, accent: 0x3AA99F, onAccent: 0x100F0F, lecture: 0xD0A215, rec: 0xD14D41)
        case .gruvbox: Tokens(bg: 0x282828, card: 0x32302F, sub: 0xA89984, track: 0x45403D, hero: 0x45403D, heroTile: 0x5A524C, heroInk: 0xD4BE98, heroSub: 0xA89984, accent: 0x7DAEA3, onAccent: 0x282828, lecture: 0xD8A657, rec: 0xEA6962)
        case .solarized: Tokens(bg: 0x002B36, card: 0x073642, sub: 0x93A1A1, track: 0x0E4452, hero: 0x0E4452, heroTile: 0x165566, heroInk: 0xEEE8D5, heroSub: 0x93A1A1, accent: 0x2AA198, onAccent: 0x002B36, lecture: 0xB58900, rec: 0xDC322F)
        case .iceberg: Tokens(bg: 0x161821, card: 0x1E2132, sub: 0x8389A3, track: 0x2A3158, hero: 0x2A3158, heroTile: 0x363E70, heroInk: 0xC6C8D1, heroSub: 0x8389A3, accent: 0x84A0C6, onAccent: 0x161821, lecture: 0xE2A478, rec: 0xE27878)
        case .melange: Tokens(bg: 0x292522, card: 0x34302C, sub: 0xC1A78E, track: 0x403A36, hero: 0x403A36, heroTile: 0x4D4540, heroInk: 0xECE1D7, heroSub: 0xC1A78E, accent: 0xA3A9CE, onAccent: 0x292522, lecture: 0xE49B5D, rec: 0xD47766)
        case .terracotta: Tokens(bg: 0x05151B, card: 0x071E26, sub: 0xB9C0DA, track: 0x092731, hero: 0x114B5F, heroTile: 0x25596E, heroInk: 0xF1F3F8, heroSub: 0xB9C0DA, accent: 0xE8985E, onAccent: 0x05151B, lecture: 0xD5E1A3, rec: 0xF56545)
        case .harbor: Tokens(bg: 0x0B1225, card: 0x101935, sub: 0xCAD2C5, track: 0x1F2841, hero: 0x132B45, heroTile: 0x14364F, heroInk: 0xEEF4ED, heroSub: 0xCAD2C5, accent: 0x5D9FA9, onAccent: 0x101935, lecture: 0x919482, rec: 0xE5534B)
        }
    }

    /// 跟著淺色／深色自動切換的顏色
    func color(_ key: KeyPath<Tokens, UInt32>) -> Color {
        let l = light[keyPath: key], d = dark[keyPath: key]
        return Color(uiColor: UIColor { traits in
            UIColor(hex: traits.userInterfaceStyle == .dark ? d : l)
        })
    }
}

private extension UIColor {
    convenience init(hex: UInt32) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255,
                  green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255,
                  alpha: 1)
    }
}

/// 外觀模式
enum AppearanceMode: String, CaseIterable, Identifiable, Sendable {
    case system, light, dark
    var id: String { rawValue }
    var title: String {
        switch self {
        case .system: "自動"
        case .light: "淺色"
        case .dark: "深色"
        }
    }
    var scheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

/// 上課畫面：閱讀（中文為主、可回頭看）或字幕（深色大字，只看最新幾句）
enum LectureDisplayMode: String, CaseIterable, Identifiable, Sendable {
    case reading, captions
    var id: String { rawValue }
    var title: String { self == .reading ? "閱讀" : "字幕" }
    var symbol: String { self == .reading ? "text.alignleft" : "captions.bubble" }
}

/// 外觀設定（存在 UserDefaults）。`Theme.*` 讀 palette 時會被 Observation 追蹤，換配色整個 App 重畫。
@MainActor
@Observable
final class ThemeStore {
    static let shared = ThemeStore()
    private let defaults = UserDefaults.standard

    var palette: AppPalette { didSet { defaults.set(palette.rawValue, forKey: "themePalette") } }
    var appearance: AppearanceMode { didSet { defaults.set(appearance.rawValue, forKey: "themeAppearance") } }
    var lectureMode: LectureDisplayMode { didSet { defaults.set(lectureMode.rawValue, forKey: "lectureDisplayMode") } }

    private init() {
        palette = AppPalette(rawValue: defaults.string(forKey: "themePalette") ?? "") ?? .system
        appearance = AppearanceMode(rawValue: defaults.string(forKey: "themeAppearance") ?? "") ?? .system
        lectureMode = LectureDisplayMode(rawValue: defaults.string(forKey: "lectureDisplayMode") ?? "") ?? .reading
    }
}

/// 畫面用的顏色
@MainActor
enum Theme {
    private static var p: AppPalette { ThemeStore.shared.palette }
    static var bg: Color { p.color(\.bg) }
    static var card: Color { p.color(\.card) }
    static var sub: Color { p.color(\.sub) }
    static var track: Color { p.color(\.track) }
    static var hero: Color { p.color(\.hero) }
    static var heroTile: Color { p.color(\.heroTile) }
    static var heroInk: Color { p.color(\.heroInk) }
    static var heroSub: Color { p.color(\.heroSub) }
    static var accent: Color { p.color(\.accent) }
    static var onAccent: Color { p.color(\.onAccent) }
    static var lecture: Color { p.color(\.lecture) }
    static var rec: Color { p.color(\.rec) }
    /// 上課專注畫面：OLED 純黑，像素不發光最省電
    static let oled = Color(uiColor: .black)
}

/// 膠囊按鈕：自己的底色、按下時變淡
struct PillButtonStyle: ButtonStyle {
    var fill: Color
    var ink: Color
    var height: CGFloat = 44

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(ink)
            .frame(minHeight: height)
            .padding(.horizontal, 14)
            .background(fill, in: .capsule)
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(.capsule)
            .animation(.smooth(duration: 0.15), value: configuration.isPressed)
    }
}

extension View {
    /// List／Form 用配色的底色
    func themedList() -> some View {
        scrollContentBackground(.hidden).background(Theme.bg)
    }
}

/// 設定 → 外觀
struct AppearanceSettingsView: View {
    @Environment(ThemeStore.self) private var theme

    var body: some View {
        @Bindable var theme = theme
        Form {
            Section("模式") {
                Picker("模式", selection: $theme.appearance) {
                    ForEach(AppearanceMode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }

            Section("配色") {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                    ForEach(AppPalette.allCases) { palette in
                        PaletteSwatch(palette: palette, selected: theme.palette == palette) {
                            withAnimation(.smooth) { theme.palette = palette }
                        }
                    }
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }

            Section {
                Picker("上課時預設顯示", selection: $theme.lectureMode) {
                    ForEach(LectureDisplayMode.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) }
                }
                .listRowBackground(Theme.card)
            } footer: {
                Text("閱讀：中文翻譯為主，可以往回看。字幕：深色底大字，只顯示最新幾句。上課時隨時可以在上方切換。")
            }
        }
        .themedList()
        .navigationTitle("外觀")
        .navigationBarTitleDisplayMode(.inline)
        .sensoryFeedback(.selection, trigger: theme.palette)
        .sensoryFeedback(.selection, trigger: theme.appearance)
    }
}

/// 配色縮圖：用那組配色的底色畫一張小小的今天頁（深色錄音卡、色帶），下面是名字。
private struct PaletteSwatch: View {
    let palette: AppPalette
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                RoundedRectangle(cornerRadius: 6)
                    .fill(palette.color(\.hero))
                    .frame(height: 16)
                    .overlay(alignment: .leading) {
                        Circle().fill(palette.color(\.rec)).frame(width: 5, height: 5).padding(.leading, 6)
                    }
                HStack(spacing: 0) {
                    Rectangle().fill(palette.color(\.track))
                    Rectangle().fill(palette.color(\.accent)).frame(width: 14)
                    Rectangle().fill(palette.color(\.track)).frame(width: 8)
                    Rectangle().fill(palette.color(\.lecture)).frame(width: 12)
                    Rectangle().fill(palette.color(\.track))
                }
                .frame(height: 6)
                .clipShape(.capsule)
                HStack(spacing: 4) {
                    Text(palette.title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.color(\.sub))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Spacer(minLength: 0)
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(palette.color(\.accent))
                    }
                }
                .padding(.top, 2)
            }
            .padding(8)
            .background(palette.color(\.card), in: .rect(cornerRadius: 10))
            .padding(6)
            .frame(maxWidth: .infinity)
            .background(palette.color(\.bg), in: .rect(cornerRadius: 16))
            .overlay {
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(selected ? palette.color(\.accent) : palette.color(\.track), lineWidth: selected ? 2.5 : 1)
            }
            .contentShape(.rect(cornerRadius: 16))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(palette.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
