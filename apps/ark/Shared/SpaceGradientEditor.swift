import BrowserCore
import SwiftUI

struct SpaceGradientEditor: View {
    @Binding var gradient: SpaceGradient?
    let save: () -> Void
    @Environment(\.self) private var environment

    var body: some View {
        Toggle("Gradient", isOn: Binding(get: { gradient != nil }, set: { enabled in
            gradient = enabled ? SpaceGradient(colours: ["#516BB4", "#8A5892"], angle: 135, grain: false) : nil
            save()
        }))
        if let current = gradient {
            current.surface.frame(height: 24).clipShape(.rect(cornerRadius: 6))
            ForEach(current.colours.indices, id: \.self) { index in
                ColorPicker("Colour \(index + 1)", selection: Binding(get: {
                    current.colors[index]
                }, set: { color in
                    guard let latest = gradient, latest.colours.indices.contains(index) else { return }
                    let value = color.resolve(in: environment)
                    func byte(_ component: Float) -> Int { Int((255 * min(1, max(0, component))).rounded()) }
                    var stops = latest.colours
                    stops[index] = String(format: "#%02X%02X%02X", byte(value.red), byte(value.green), byte(value.blue))
                    update(stops, latest.angle, latest.grain)
                }), supportsOpacity: false)
            }
            Button(current.colours.count == 2 ? "Add third colour" : "Remove third colour") {
                let stops = current.colours.count == 2 ? current.colours + ["#428279"] : Array(current.colours.prefix(2))
                update(stops, current.angle, current.grain)
            }
            Slider(value: Binding(get: {
                let angle = current.angle.truncatingRemainder(dividingBy: 360)
                return angle < 0 ? angle + 360 : angle
            }, set: { update(current.colours, $0, current.grain) }), in: 0...360) { Text("Angle") }
            Toggle("Grain", isOn: Binding(get: { current.grain }, set: { update(current.colours, current.angle, $0) }))
        }
    }

    private func update(_ stops: [String], _ angle: Double, _ grain: Bool) {
        guard let next = SpaceGradient(colours: stops, angle: angle, grain: grain) else { return }
        gradient = next
        save()
    }
}
