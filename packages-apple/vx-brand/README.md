# VxBrand

A Swift package for Vezham apps on macOS 26, iOS 26 and iPadOS 26.
Both VxAbout and VxMembership use this package.

```swift
import SwiftUI
import VxBrand

struct CompanyLink: View {
    var body: some View {
        Link(destination: Vezham.website) {
            HStack {
                VezhamMark().frame(width: 18, height: 18)
                Text(verbatim: Vezham.copyright)
            }
        }
    }
}
```

The SVG uses the foreground colour of the surrounding view. Keep a text
label or an accessibility label alongside the decorative mark.
`Vezham.year` uses the current Gregorian year.
