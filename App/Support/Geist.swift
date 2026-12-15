import SwiftUI
import UIKit
import CoreText
import KeyboardCore

/// The text styles used in the app, all set in Geist Sans.
enum GeistStyle {
    case largeTitle, title, headline, body, secondary, caption

    var size: CGFloat {
        switch self {
        case .largeTitle: 34
        case .title: 24
        case .headline: 17
        case .body: 17
        case .secondary: 15
        case .caption: 13
        }
    }

    var textStyle: Font.TextStyle {
        switch self {
        case .largeTitle: .largeTitle
        case .title: .title2
        case .headline: .headline
        case .body: .body
        case .secondary: .subheadline
        case .caption: .caption
        }
    }

    var defaultWeight: KeyboardFont.Weight {
        switch self {
        case .largeTitle, .title, .headline: .semiBold
        default: .regular
        }
    }
}

extension Font {
    /// Geist Sans at an app text style. Scales with Dynamic Type.
    static func geist(_ style: GeistStyle, weight: KeyboardFont.Weight? = nil) -> Font {
        .custom(KeyboardFont.geistSans.postScriptName(weight: weight ?? style.defaultWeight), size: style.size, relativeTo: style.textStyle)
    }

    /// A bundled keyboard font at a fixed size, for showing its name in itself.
    static func keyboardFont(_ font: KeyboardFont, size: CGFloat = 17, weight: KeyboardFont.Weight = .medium) -> Font {
        .custom(font.postScriptName(weight: weight), size: size, relativeTo: .body)
    }
}

enum GeistSetup {
    /// Registers the bundled fonts if iOS has not already loaded them from `UIAppFonts`,
    /// then styles the UIKit bars and controls that SwiftUI does not restyle.
    @MainActor static func prepare() {
        if UIFont(name: "Geist-Regular", size: 17) == nil {
            let names = ["Geist-Regular", "Geist-Medium", "Geist-SemiBold", "GeistMono-Regular", "GeistMono-Medium", "GeistMono-SemiBold"]
            let urls = names.compactMap { Bundle.main.url(forResource: $0, withExtension: "ttf", subdirectory: "Assets/Fonts") } as [URL]
            CTFontManagerRegisterFontURLs(urls as CFArray, .process, true, nil)
        }
        guard let semibold = UIFont(name: "Geist-SemiBold", size: 17),
              let large = UIFont(name: "Geist-SemiBold", size: 34),
              let medium = UIFont(name: "Geist-Medium", size: 13),
              let segment = UIFont(name: "Geist-Medium", size: 14)
        else { return }
        let bar = UINavigationBarAppearance()
        bar.configureWithDefaultBackground()
        bar.titleTextAttributes = [.font: semibold]
        bar.largeTitleTextAttributes = [.font: large]
        UINavigationBar.appearance().standardAppearance = bar
        UINavigationBar.appearance().scrollEdgeAppearance = bar
        UITabBarItem.appearance().setTitleTextAttributes([.font: medium], for: .normal)
        UISegmentedControl.appearance().setTitleTextAttributes([.font: segment], for: .normal)
        UISegmentedControl.appearance().setTitleTextAttributes([.font: segment], for: .selected)
    }
}
