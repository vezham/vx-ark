import SwiftUI
import UIKit
import BrowserCore

struct SiteStyleEditor: View {
    @Environment(BrowserState.self) private var browser
    let host: String
    @State var css: String
    @State var hiddenElements: [HiddenSiteElement]
    @State var font: SiteStyleFont
    @State var accent: String?
    @State private var previewingSelector: String?
    @State private var saveFailed = false
    @State private var sheetSize: PresentationDetent = .large

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(host).foregroundStyle(.secondary)
                    Picker("Page font", selection: $font) {
                        ForEach(SiteStyleFont.allCases) { option in Text(option.title).tag(option) }
                    }
                    ColorPicker("Accent color", selection: accentColor, supportsOpacity: false)
                    if accent != nil {
                        Button("Remove accent", role: .destructive) { accent = nil }
                    }
                    TextEditor(text: $css)
                        .font(.body.monospaced())
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .accessibilityLabel("Custom CSS")
                        .padding(4)
                        .frame(minHeight: 180, maxHeight: 280)
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.quaternary))
                    Button("Clear CSS") { css = "" }
                        .disabled(css.isEmpty)
                    if !hiddenElements.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("Hidden elements").font(.headline)
                                Spacer()
                                Button("Restore All") {
                                    do {
                                        try browser.restoreAllSiteElements(for: host)
                                        hiddenElements = []
                                        previewingSelector = nil
                                        browser.previewSiteElement(nil, for: host)
                                    } catch { saveFailed = true }
                                }
                            }
                            ForEach(hiddenElements) { element in
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(element.label).lineLimit(1)
                                        if let note = element.note {
                                            Text(note).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                        }
                                    }
                                    Spacer(minLength: 8)
                                    Button(previewingSelector == element.selector ? "Done" : "Preview") {
                                        let next = previewingSelector == element.selector ? nil : element.selector
                                        previewingSelector = next
                                        browser.previewSiteElement(next, for: host)
                                        sheetSize = next == nil ? .large : .fraction(0.25)
                                    }
                                    .accessibilityLabel(previewingSelector == element.selector
                                                        ? "End preview of \(element.label)" : "Preview \(element.label)")
                                    Button("Restore") {
                                        do {
                                            try browser.restoreSiteElement(element.selector, for: host)
                                            hiddenElements.removeAll { $0.selector == element.selector }
                                            if previewingSelector == element.selector {
                                                previewingSelector = nil
                                                browser.previewSiteElement(nil, for: host)
                                            }
                                        } catch { saveFailed = true }
                                    }
                                    .accessibilityLabel("Restore \(element.label)")
                                }
                            }
                        }
                    }
                    if saveFailed {
                        Text("Couldn’t save the site style.").font(.footnote).foregroundStyle(.red)
                    }
                }
                .padding()
            }
            .navigationTitle("Site Style")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if previewingSelector != nil {
                        Button("End Preview") {
                            previewingSelector = nil
                            browser.previewSiteElement(nil, for: host)
                            sheetSize = .large
                        }
                    } else {
                        Button("Cancel") { browser.siteStyleHost = nil }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        do { try browser.saveSiteStyle(css, font: font, accent: accent, for: host) }
                        catch { saveFailed = true }
                    }
                }
            }
        }
        .presentationDetents([.fraction(0.25), .large], selection: $sheetSize)
        .presentationBackgroundInteraction(.enabled(upThrough: .fraction(0.25)))
        .onDisappear {
            previewingSelector = nil
            browser.previewSiteElement(nil, for: host)
        }
    }

    private var accentColor: Binding<Color> {
        Binding {
            guard let accent, accent.count == 7, let value = UInt32(accent.dropFirst(), radix: 16) else { return .accentColor }
            return Color(.sRGB, red: Double((value >> 16) & 255) / 255,
                         green: Double((value >> 8) & 255) / 255, blue: Double(value & 255) / 255)
        } set: { value in
            var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
            guard UIColor(value).getRed(&red, green: &green, blue: &blue, alpha: &alpha) else { return }
            func channel(_ value: CGFloat) -> Int { Int((min(max(value, 0), 1) * 255).rounded()) }
            accent = String(format: "#%02X%02X%02X", channel(red), channel(green), channel(blue))
        }
    }
}
