import SwiftUI

struct ArkSignupLink: View {
    var body: some View {
        if let raw = Bundle.main.object(forInfoDictionaryKey: "ArkSignupURL") as? String,
           let url = URL(string: raw), url.scheme == "https", url.host != nil {
            if url.host?.lowercased().hasSuffix(".invalid") == true {
                LabeledContent("Ark news and beta signup", value: "Coming soon")
            } else {
                Link("Ark news and beta signup", destination: url)
            }
        }
    }
}
