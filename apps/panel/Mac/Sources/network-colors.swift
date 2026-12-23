import SwiftUI

struct NetworkColors: Codable, Equatable, Sendable {
  enum Shade: Codable, Equatable, Sendable {
    case green, red
    case rgb(Double, Double, Double)

    var native: NSColor {
      switch self {
      case .green: .systemGreen
      case .red: .systemRed
      case .rgb(let r, let g, let b): NSColor(srgbRed: r, green: g, blue: b, alpha: 1)
      }
    }

    var color: Color {
      get { Color(nsColor: native) }
      set {
        guard let rgb = NSColor(newValue).usingColorSpace(.sRGB) else { return }
        self = .rgb(rgb.redComponent, rgb.greenComponent, rgb.blueComponent)
      }
    }
  }

  var download = Shade.green
  var upload = Shade.red
  var useInMenuBar = false

  mutating func resetColors() {
    download = .green
    upload = .red
  }
}

struct NetworkSpeedSettings: View {
  @ObservedObject var model: PanelModel

  var body: some View {
    Section("Network speed") {
      Toggle("Show network speed in the menu bar", isOn: $model.showNetworkSpeed)
      Toggle("Use colors in the menu bar", isOn: $model.networkColors.useInMenuBar)
        .accessibilityLabel("Use colors in the menu bar")
        .disabled(!model.showNetworkSpeed)
      HStack(spacing: 8) {
        Text("Download").accessibilityHidden(true)
        ColorPicker(
          "", selection: $model.networkColors.download.color, supportsOpacity: false
        )
        .labelsHidden().frame(width: 50).accessibilityLabel("Download")
        Text("Upload").padding(.leading, 12).accessibilityHidden(true)
        ColorPicker("", selection: $model.networkColors.upload.color, supportsOpacity: false)
          .labelsHidden().frame(width: 50).accessibilityLabel("Upload")
        Spacer()
        Button("Reset Colors") { model.networkColors.resetColors() }
          .disabled(model.networkColors.download == .green && model.networkColors.upload == .red)
      }
      Text(
        "In Pulse, download is solid and upload is dashed. The menu bar shows download above upload. Both include local transfers."
      )
      .supporting()
    }
  }
}
