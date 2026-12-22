import SwiftUI
import VxBrand
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// A standalone About window on Mac or the contents of a mobile Settings page.
/// The host controls navigation through the actions and SwiftUI's openURL environment.
public struct VxAboutView: View {
    private let appName: String
    private let badge: String?
    private let detail: String?
    private let repository: URL?
    private let whatsNew: (() -> Void)?
    private let credits: (() -> Void)?
    private let icon: Image?
    private let version = VxAppVersion()
    @State private var copied = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    public init(appName: String, icon: Image? = nil, badge: String? = nil, detail: String? = nil,
                repository: URL? = nil, whatsNew: (() -> Void)? = nil, credits: (() -> Void)? = nil) {
        self.appName = appName
        self.icon = icon
        self.badge = badge
        self.detail = detail
        self.repository = repository
        self.whatsNew = whatsNew
        self.credits = credits
    }

    public var body: some View {
        #if os(macOS)
        content
            .frame(minWidth: 320)
            .containerBackground(for: .window) {
                if reduceTransparency {
                    Color(nsColor: .windowBackgroundColor)
                } else {
                    Color.clear.glassEffect(.regular, in: .rect)
                        // Keep links readable over light and dark windows behind the glass.
                        .overlay(scheme == .dark ? Color.black.opacity(0.68) : Color.white.opacity(0.55))
                }
            }
        #else
        ScrollView {
            content.frame(maxWidth: .infinity).padding(.vertical, 24)
        }
        .scrollBounceBehavior(.basedOnSize)
        #endif
    }

    private var content: some View {
        VStack(spacing: 16) {
            VStack(spacing: 6) {
                applicationIcon
                    .frame(width: 64, height: 64)
                    .accessibilityHidden(true)
                HStack(spacing: 6) {
                    Text(appName).font(.title2.bold())
                    if let badge {
                        Text(badge).font(.caption.bold())
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(.quaternary, in: Capsule())
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
                VStack(spacing: 3) {
                    Text("Version \(version.display)")
                    if let detail { Text(detail).foregroundStyle(.primary.opacity(0.74)) }
                }
                .textSelection(.enabled)
                if let whatsNew {
                    Button("What’s New", action: whatsNew)
                        #if os(macOS)
                        .buttonStyle(.link)
                        #endif
                }
            }

            Button(action: copyVersion) {
                Label(copied ? "Copied" : "Copy Version Info",
                      systemImage: copied ? "checkmark" : "doc.on.doc")
                    .frame(minWidth: 132)
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.capsule)
            .task(id: copied) {
                guard copied else { return }
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                copied = false
            }

            VStack(spacing: 12) {
                if repository != nil || credits != nil {
                    HStack(spacing: 8) {
                        if let repository { Link("GitHub", destination: repository) }
                        if repository != nil && credits != nil {
                            Text("·").foregroundStyle(.secondary).accessibilityHidden(true)
                        }
                        if let credits { Button("Credits", action: credits) }
                    }
                    #if os(macOS)
                    .buttonStyle(.link)
                    #endif
                }
                Link(destination: Vezham.website) {
                    HStack(spacing: 5) {
                        VezhamMark().frame(width: 18, height: 18)
                        Text(verbatim: "Vezham © \(Vezham.year)").font(.callout.weight(.medium))
                    }
                    .foregroundStyle(.primary.opacity(0.74))
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help("Visit vezham.com")
            }
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 24).padding(.top, 10).padding(.bottom, 22)
    }

    private func copyVersion() {
        let report = version.report(appName: appName, badge: badge, detail: detail)
        #if os(macOS)
        let board = NSPasteboard.general
        board.clearContents()
        copied = board.setString(report, forType: .string)
        if !copied { NSSound.beep() }
        #else
        UIPasteboard.general.string = report
        copied = true
        #endif
    }

    @ViewBuilder private var applicationIcon: some View {
        #if os(macOS)
        if let icon {
            icon.resizable().scaledToFit()
        } else {
            VxAppIcon()
        }
        #else
        (icon ?? Self.mobileIcon).resizable().scaledToFit()
            .clipShape(.rect(cornerRadius: 14, style: .continuous))
        #endif
    }

    #if os(iOS)
    private static var mobileIcon: Image {
        let icons = Bundle.main.object(forInfoDictionaryKey: "CFBundleIcons") as? [String: Any]
        let primary = icons?["CFBundlePrimaryIcon"] as? [String: Any]
        let files = primary?["CFBundleIconFiles"] as? [String]
        if let name = files?.last, let icon = UIImage(named: name) { return Image(uiImage: icon) }
        return Image(systemName: "app")
    }
    #endif
}
