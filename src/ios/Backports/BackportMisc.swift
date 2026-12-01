import SwiftUI
import UIKit
import QuickLook

// MARK: - AnyShape (iOS 16 backport)

/// Backport of SwiftUI's `AnyShape` (iOS 16+).
public struct AnyShape: Shape {
    private let pathMaker: (CGRect) -> Path

    public init<S: Shape>(_ shape: S) {
        pathMaker = { rect in shape.path(in: rect) }
    }

    public func path(in rect: CGRect) -> Path {
        pathMaker(rect)
    }
}

// MARK: - UnevenRoundedRectangle (iOS 16.4 backport)

/// Backport of SwiftUI's `UnevenRoundedRectangle` (iOS 16.4+) with
/// per-corner radii. Continuous-corner style is approximated with circular
/// arcs (visually near-identical at the radii this app uses).
public struct UnevenRoundedRectangle: Shape {
    public var topLeadingRadius: CGFloat
    public var bottomLeadingRadius: CGFloat
    public var bottomTrailingRadius: CGFloat
    public var topTrailingRadius: CGFloat
    public var style: RoundedCornerStyle

    public init(topLeadingRadius: CGFloat = 0,
                bottomLeadingRadius: CGFloat = 0,
                bottomTrailingRadius: CGFloat = 0,
                topTrailingRadius: CGFloat = 0,
                style: RoundedCornerStyle = .continuous) {
        self.topLeadingRadius = topLeadingRadius
        self.bottomLeadingRadius = bottomLeadingRadius
        self.bottomTrailingRadius = bottomTrailingRadius
        self.topTrailingRadius = topTrailingRadius
        self.style = style
    }

    public func path(in rect: CGRect) -> Path {
        var path = Path()
        let tl = min(topLeadingRadius, min(rect.width, rect.height) / 2)
        let bl = min(bottomLeadingRadius, min(rect.width, rect.height) / 2)
        let br = min(bottomTrailingRadius, min(rect.width, rect.height) / 2)
        let tr = min(topTrailingRadius, min(rect.width, rect.height) / 2)

        path.move(to: CGPoint(x: rect.minX + tl, y: rect.minY))
        // Top edge → top-right corner
        path.addLine(to: CGPoint(x: rect.maxX - tr, y: rect.minY))
        if tr > 0 {
            path.addArc(center: CGPoint(x: rect.maxX - tr, y: rect.minY + tr),
                        radius: tr, startAngle: .degrees(-90), endAngle: .degrees(0), clockwise: false)
        }
        // Right edge → bottom-right corner
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - br))
        if br > 0 {
            path.addArc(center: CGPoint(x: rect.maxX - br, y: rect.maxY - br),
                        radius: br, startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
        }
        // Bottom edge → bottom-left corner
        path.addLine(to: CGPoint(x: rect.minX + bl, y: rect.maxY))
        if bl > 0 {
            path.addArc(center: CGPoint(x: rect.minX + bl, y: rect.maxY - bl),
                        radius: bl, startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false)
        }
        // Left edge → top-left corner
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + tl))
        if tl > 0 {
            path.addArc(center: CGPoint(x: rect.minX + tl, y: rect.minY + tl),
                        radius: tl, startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
        }
        path.closeSubpath()
        return path
    }
}

// MARK: - LabeledContent (iOS 16 backport)

/// Backport of SwiftUI's `LabeledContent` (iOS 16+). Forwards to the real
/// implementation on iOS 16+; falls back to an equivalent HStack layout below.
public struct LabeledContent<Label: View, Value: View>: View {
    private let label: Label
    private let value: Value

    /// General form: `LabeledContent { value } label: { label }`.
    public init(@ViewBuilder content: () -> Value, @ViewBuilder label: () -> Label) {
        self.label = label()
        self.value = content()
    }

    public var body: some View {
        if #available(iOS 16.0, *) {
            SwiftUI.LabeledContent(content: { value }, label: { label })
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                label
                Spacer(minLength: 8)
                value.foregroundStyle(.secondary)
            }
        }
    }
}

public extension LabeledContent where Label == Text, Value == Text {
    init(_ titleKey: LocalizedStringKey, value: some StringProtocol) {
        self.label = Text(titleKey)
        self.value = Text(String(value))
    }

    init(_ title: some StringProtocol, value: some StringProtocol) {
        self.label = Text(String(title))
        self.value = Text(String(value))
    }
}

public extension LabeledContent where Label == Text {
    init(_ titleKey: LocalizedStringKey, @ViewBuilder content: () -> Value) {
        self.label = Text(titleKey)
        self.value = content()
    }

    init(_ title: some StringProtocol, @ViewBuilder content: () -> Value) {
        self.label = Text(String(title))
        self.value = content()
    }
}

// MARK: - ShareLink (iOS 16 backport)

/// Backport of the `ShareLink(item:)` forms used by the app. Forwards to the
/// real ShareLink on iOS 16+; presents a UIActivityViewController on iOS 15.
public struct ShareLink<Label: View>: View {
    private enum Payload {
        case url(URL)
        case string(String)
    }

    private let payload: Payload
    private let label: Label

    public init(item: URL, @ViewBuilder label: () -> Label) {
        payload = .url(item)
        self.label = label()
    }

    public init(item: String, @ViewBuilder label: () -> Label) {
        payload = .string(item)
        self.label = label()
    }

    public var body: some View {
        if #available(iOS 16.0, *) {
            switch payload {
            case .url(let url): SwiftUI.ShareLink(item: url) { label }
            case .string(let string): SwiftUI.ShareLink(item: string) { label }
            }
        } else {
            Button {
                BackportSharePresenter.present(urlOrString)
            } label: {
                label
            }
        }
    }

    private var urlOrString: Any {
        switch payload {
        case .url(let url): return url
        case .string(let string): return string
        }
    }
}

public extension ShareLink where Label == Image {
    /// Default icon, matching the system `ShareLink(item:)`.
    init(item: URL) {
        self.init(item: item) { Image(systemName: "square.and.arrow.up") }
    }

    init(item: String) {
        self.init(item: item) { Image(systemName: "square.and.arrow.up") }
    }
}

enum BackportSharePresenter {
    @MainActor
    static func present(_ item: Any) {
        guard let windowScene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }),
              let window = windowScene.windows.first(where: { $0.isKeyWindow }) ?? windowScene.windows.first
        else { return }
        var top: UIViewController = window.rootViewController ?? UIViewController()
        while let presented = top.presentedViewController { top = presented }
        let activity = UIActivityViewController(activityItems: [item], applicationActivities: nil)
        // iPad: anchor to the middle of the screen.
        if let popover = activity.popoverPresentationController {
            popover.sourceView = top.view
            popover.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 1, height: 1)
            popover.permittedArrowDirections = []
        }
        top.present(activity, animated: true)
    }
}

// MARK: - Small no-op / legacy shims

/// Backport of SwiftUI's `ScrollIndicatorVisibility` (iOS 16+).
public struct ScrollIndicatorVisibility: Hashable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let automatic = ScrollIndicatorVisibility(rawValue: 0)
    public static let visible = ScrollIndicatorVisibility(rawValue: 1)
    public static let hidden = ScrollIndicatorVisibility(rawValue: 2)
}

public extension View {
    /// Backport of `View.scrollIndicators(_:)` (iOS 16+). Indicators already
    /// show during scrolling on iOS 15, so this is a no-op there.
    func scrollIndicators(_ visibility: ScrollIndicatorVisibility) -> some View {
        self
    }

    /// Backport of `View.scrollContentBackground(_:)` (iOS 16+). No-op on
    /// iOS 15 — List keeps its default background there.
    func scrollContentBackground(_ visibility: Visibility) -> some View {
        self
    }

    /// Backport of `View.persistentSystemOverlays(_:)` (iOS 16+). No-op on
    /// iOS 15 (no persistent overlays exist there).
    func persistentSystemOverlays(_ visibility: Visibility) -> some View {
        self
    }

    /// Backport of `View.statusBarHidden(_:)` (iOS 16); maps to the legacy
    /// `statusBar(hidden:)` modifier.
    ///
    /// Renamed: current SDKs ship `View.statusBarHidden(_:)` too, and two
    /// identical signatures on `View` make every call site ambiguous.
    func backportStatusBarHidden(_ hidden: Bool = true) -> some View {
        self.statusBar(hidden: hidden)
    }

    /// Backport of `View.toolbarBackground(_:for:)` (ShapeStyle, iOS 16+).
    ///
    /// Renamed rather than shadowed: SwiftUI ships the same signature, so a
    /// shadow makes every call site ambiguous. On iOS 15 this is a no-op (the
    /// bar keeps the system material), on 16+ it forwards to the real modifier.
    func backportToolbarBackground<S: ShapeStyle>(_ style: S, for bars: ToolbarPlacement...) -> some View {
        if #available(iOS 16.0, *) {
            let placements = bars.map(\.swiftUIPlacement)
            // `for:` is variadic and Swift will not splat an array. Expand by
            // count (call sites pass one bar). SwiftUI.ToolbarPlacement in the
            // current SDK is not an OptionSet, so it cannot be merged.
            switch placements.count {
            case 1: return AnyView(self.toolbarBackground(style, for: placements[0]))
            case 2: return AnyView(self.toolbarBackground(style, for: placements[0], placements[1]))
            case 3: return AnyView(self.toolbarBackground(style, for: placements[0], placements[1], placements[2]))
            case 4: return AnyView(self.toolbarBackground(style, for: placements[0], placements[1], placements[2], placements[3]))
            default: return AnyView(self)
            }
        }
        return AnyView(self)
    }

    /// Backport of `View.toolbarBackground(_:for:)` (Visibility, iOS 16+).
    func backportToolbarBackground(_ visibility: Visibility, for bars: ToolbarPlacement...) -> some View {
        if #available(iOS 16.0, *) {
            let placements = bars.map(\.swiftUIPlacement)
            switch placements.count {
            case 1: return AnyView(self.toolbarBackground(visibility, for: placements[0]))
            case 2: return AnyView(self.toolbarBackground(visibility, for: placements[0], placements[1]))
            case 3: return AnyView(self.toolbarBackground(visibility, for: placements[0], placements[1], placements[2]))
            case 4: return AnyView(self.toolbarBackground(visibility, for: placements[0], placements[1], placements[2], placements[3]))
            default: return AnyView(self)
            }
        }
        return AnyView(self)
    }

    /// Backport of `View.toolbar(_:for:)` (iOS 16+). Drives the underlying
    /// UINavigationController bar visibility, which works on iOS 15 too.
    func toolbar(_ visibility: Visibility, for bars: ToolbarPlacement...) -> some View {
        background(BackportNavBarVisibility(visibility: visibility))
    }

    /// Backport of `View.scrollDismissesKeyboard(_:)` (iOS 16+). Maps to the
    /// enclosing UIScrollView's keyboardDismissMode on iOS 15.
    func scrollDismissesKeyboard(_ mode: ScrollDismissesKeyboardMode) -> some View {
        background(BackportScrollKeyboardDismiss(mode: mode))
    }

    /// Backport of `View.navigationSplitViewColumnWidth(min:ideal:max:)`
    /// (iOS 16+). No-op on iOS 15 (default column widths are used).
    func navigationSplitViewColumnWidth(min: CGFloat? = nil, ideal: CGFloat? = nil, max: CGFloat? = nil) -> some View {
        self
    }
}

// MARK: - ToolbarPlacement (iOS 16 backport)

/// Backport of SwiftUI's `ToolbarPlacement` (iOS 16+).
public struct ToolbarPlacement: OptionSet, Hashable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let navigationBar = ToolbarPlacement(rawValue: 1 << 0)
    public static let tabBar = ToolbarPlacement(rawValue: 1 << 1)
    public static let bottomBar = ToolbarPlacement(rawValue: 1 << 2)
    public static let statusBar = ToolbarPlacement(rawValue: 1 << 3)

    /// Maps this shim onto the real `ToolbarPlacement` when one exists.
    @available(iOS 16.0, *)
    var swiftUIPlacement: SwiftUI.ToolbarPlacement {
        switch rawValue {
        case ToolbarPlacement.tabBar.rawValue: return .tabBar
        case ToolbarPlacement.bottomBar.rawValue: return .bottomBar
        default: return .navigationBar
        }
    }
}

struct BackportNavBarVisibility: UIViewRepresentable {
    var visibility: Visibility

    final class VisibilityView: UIView {
        var visibility: Visibility = .automatic

        override func didMoveToWindow() {
            super.didMoveToWindow()
            apply()
        }

        func apply() {
            guard window != nil else { return }
            var responder: UIResponder? = self
            var hostingVC: UIViewController?
            while let r = responder {
                if let vc = r as? UIViewController { hostingVC = vc; break }
                responder = r.next
            }
            guard let nav = hostingVC?.navigationController else { return }
            let hidden = visibility == .hidden
            if nav.isNavigationBarHidden != hidden {
                nav.setNavigationBarHidden(hidden, animated: false)
            }
        }
    }

    func makeUIView(context: Context) -> VisibilityView {
        let view = VisibilityView()
        view.visibility = visibility
        return view
    }

    func updateUIView(_ view: VisibilityView, context: Context) {
        view.visibility = visibility
        view.apply()
    }
}

// MARK: - ScrollDismissesKeyboardMode (iOS 16 backport)

/// Backport of SwiftUI's `ScrollDismissesKeyboardMode` (iOS 16+).
public struct ScrollDismissesKeyboardMode: Hashable {
    public let rawValue: Int
    init(rawValue: Int) { self.rawValue = rawValue }

    public static let automatic = ScrollDismissesKeyboardMode(rawValue: 0)
    public static let immediately = ScrollDismissesKeyboardMode(rawValue: 1)
    public static let interactively = ScrollDismissesKeyboardMode(rawValue: 2)
    public static let never = ScrollDismissesKeyboardMode(rawValue: 3)
}

struct BackportScrollKeyboardDismiss: UIViewRepresentable {
    var mode: ScrollDismissesKeyboardMode

    final class DismissView: UIView {
        var mode: ScrollDismissesKeyboardMode = .automatic

        override func didMoveToWindow() {
            super.didMoveToWindow()
            apply()
        }

        func apply() {
            guard window != nil else { return }
            var ancestor: UIView? = superview
            while let view = ancestor {
                if let scrollView = view as? UIScrollView {
                    switch mode {
                    case .never: scrollView.keyboardDismissMode = .none
                    case .immediately: scrollView.keyboardDismissMode = .onDrag
                    case .interactively: scrollView.keyboardDismissMode = .interactive
                    default: scrollView.keyboardDismissMode = .onDrag
                    }
                    return
                }
                ancestor = view.superview
            }
        }
    }

    func makeUIView(context: Context) -> DismissView {
        let view = DismissView()
        view.mode = mode
        return view
    }

    func updateUIView(_ view: DismissView, context: Context) {
        view.mode = mode
        view.apply()
    }
}

// MARK: - GrowingTextField

/// Replacement for `TextField(_:text:axis: .vertical)` (iOS 16+). On iOS 15
/// the field falls back to the native single-line TextField.
public struct GrowingTextField: View {
    private enum Title {
        case key(LocalizedStringKey)
        case raw(String)
    }

    private let title: Title
    private let text: Binding<String>

    public init(_ titleKey: LocalizedStringKey, text: Binding<String>) {
        self.title = .key(titleKey)
        self.text = text
    }

    public init(_ title: some StringProtocol, text: Binding<String>) {
        self.title = .raw(String(title))
        self.text = text
    }

    public var body: some View {
        if #available(iOS 16.0, *) {
            TextField(titleKey, text: text, axis: .vertical)
        } else {
            TextField(titleKey, text: text)
        }
    }

    private var titleKey: LocalizedStringKey {
        switch title {
        case .key(let key): return key
        case .raw(let raw): return LocalizedStringKey(raw)
        }
    }
}

// MARK: - NavigationSplitView (iOS 16 backport)

/// Backport of SwiftUI's `NavigationSplitViewVisibility` (iOS 16+).
public enum NavigationSplitViewVisibility: Equatable {
    case automatic
    case all
    case doubleColumn
    case detailOnly
    case secondaryOnly
}

/// Backport of SwiftUI's `NavigationSplitView` (iOS 16+). Forwards to the real
/// implementation on iOS 16+; falls back to a two-column NavigationView below.
public struct NavigationSplitView<Sidebar: View, Detail: View>: View {
    private let columnVisibility: Binding<NavigationSplitViewVisibility>?
    private let sidebar: Sidebar
    private let detail: Detail

    public init(columnVisibility: Binding<NavigationSplitViewVisibility>? = nil,
                @ViewBuilder sidebar: () -> Sidebar,
                @ViewBuilder detail: () -> Detail) {
        self.columnVisibility = columnVisibility
        self.sidebar = sidebar()
        self.detail = detail()
    }

    public var body: some View {
        if #available(iOS 16.0, *) {
            SwiftUI.NavigationSplitView(
                columnVisibility: mappedVisibility ?? Binding.constant(SwiftUI.NavigationSplitViewVisibility.automatic),
                sidebar: { sidebar },
                detail: { detail }
            )
        } else {
            NavigationView {
                sidebar
                detail
            }
        }
    }

    @available(iOS 16.0, *)
    private var mappedVisibility: Binding<SwiftUI.NavigationSplitViewVisibility>? {
        guard let columnVisibility else { return nil }
        return Binding(
            get: { Self.map(columnVisibility.wrappedValue) },
            set: { columnVisibility.wrappedValue = Self.unmap($0) }
        )
    }

    @available(iOS 16.0, *)
    private static func map(_ value: NavigationSplitViewVisibility) -> SwiftUI.NavigationSplitViewVisibility {
        switch value {
        case .automatic: return .automatic
        case .all: return .all
        case .doubleColumn: return .doubleColumn
        case .detailOnly: return .detailOnly
        case .secondaryOnly: return .automatic
        }
    }

    @available(iOS 16.0, *)
    private static func unmap(_ value: SwiftUI.NavigationSplitViewVisibility) -> NavigationSplitViewVisibility {
        switch value {
        case .all: return .all
        case .doubleColumn: return .doubleColumn
        case .detailOnly: return .detailOnly
        default: return .automatic
        }
    }
}

// MARK: - Locale (iOS 15 fallbacks)

public extension Locale {
    /// iOS 15 fallback for `Locale.language.languageCode?.identifier` (iOS 16+).
    /// `Locale.languageCode` carries the same value and has been available since
    /// iOS 10; it is only *deprecated* on iOS 16+, never removed.
    var backportLanguageCode: String? {
        if #available(iOS 16.0, *) {
            return language.languageCode?.identifier
        }
        return languageCode
    }

    /// iOS 15 fallback for `Locale.region?.identifier` (iOS 16+).
    var backportRegionCode: String? {
        if #available(iOS 16.0, *) {
            return region?.identifier
        }
        return regionCode
    }
}

// MARK: - quickLookPreview (iOS 16 backport)
//
// SwiftUI's `.quickLookPreview(_:)` is iOS 16.0+. Referencing it from code
// that also runs on iOS 15 build-links `_QuickLook_SwiftUI.framework` into
// the app; dyld then refuses to launch the whole process on iOS 15 with
// "Library not loaded: /System/Library/Frameworks/_QuickLook_SwiftUI.framework".
// Wrapping the call in an availability check keeps the reference weak, and
// iOS 15 gets an equivalent QLPreviewController presented in a sheet.

public extension View {
    /// iOS 15-safe replacement for `View.quickLookPreview(_:)`.
    @ViewBuilder
    func minisQuickLookPreview(_ url: Binding<URL?>) -> some View {
        if #available(iOS 16.0, *) {
            self.quickLookPreview(url)
        } else {
            self.sheet(item: Binding(
                get: { url.wrappedValue.map(MinisQuickLookItem.init) },
                set: { url.wrappedValue = $0?.url }
            )) { item in
                MinisQuickLookContainer(url: item.url)
            }
        }
    }
}

public struct MinisQuickLookItem: Identifiable {
    public let url: URL
    public var id: String { url.absoluteString }
    public init(_ url: URL) { self.url = url }
}

private struct MinisQuickLookContainer: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> QLPreviewController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: QLPreviewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(url: url) }

    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        let url: URL
        init(url: URL) { self.url = url }

        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }

        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem {
            url as NSURL
        }
    }
}

// MARK: - ViewThatFits (iOS 16 backport)

private struct BackportAvailableWidthKey: PreferenceKey {
    static var defaultValue: CGFloat = .infinity
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

private struct BackportIdealWidthKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// Backport of SwiftUI's `ViewThatFits` (iOS 16), two candidates.
///
/// The primary content is laid out once at its natural width in a hidden
/// background pass; if that width exceeds the container the fallback is shown
/// instead. Nested instances cover the three-candidate sites.
public struct BackportViewThatFits<Primary: View, Fallback: View>: View {
    private let primary: Primary
    private let fallback: Fallback

    @State private var idealWidth: CGFloat = 0
    @State private var availableWidth: CGFloat = .infinity

    public init(@ViewBuilder primary: () -> Primary, @ViewBuilder fallback: () -> Fallback) {
        self.primary = primary()
        self.fallback = fallback()
    }

    private var useFallback: Bool {
        availableWidth.isFinite && idealWidth > 0 && idealWidth > availableWidth + 0.5
    }

    public var body: some View {
        Group {
            if useFallback { fallback } else { primary }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            GeometryReader { proxy in
                Color.clear.preference(key: BackportAvailableWidthKey.self, value: proxy.size.width)
            }
        )
        .onPreferenceChange(BackportAvailableWidthKey.self) { availableWidth = $0 }
        .background(
            primary
                .fixedSize()
                .background(
                    GeometryReader { proxy in
                        Color.clear.preference(key: BackportIdealWidthKey.self, value: proxy.size.width)
                    }
                )
                .hidden()
        )
        .onPreferenceChange(BackportIdealWidthKey.self) { idealWidth = $0 }
    }
}

public extension View {
    /// Backport of `View.contextMenu(menuItems:preview:)` (iOS 16). The preview
    /// is a 16-only affordance, so iOS 15 gets the menu on its own.
    ///
    /// Called with two trailing closures, which is what the real modifier's
    /// signature allows and what the call sites already looked like.
    @ViewBuilder
    func backportContextMenu<M: View, P: View>(
        @ViewBuilder menuItems: () -> M,
        @ViewBuilder preview: () -> P
    ) -> some View {
        if #available(iOS 16.0, *) {
            self.contextMenu(menuItems: menuItems, preview: preview)
        } else {
            self.contextMenu(menuItems: menuItems)
        }
    }
}
