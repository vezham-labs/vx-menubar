import DisplayKit
import LinkKit
import SwiftUI

struct MacPicker: View {
  let macs: [TrustedPeer]
  let attention: Set<UUID>
  @Binding var selection: UUID?

  var body: some View {
    ViewThatFits(in: .horizontal) {
      picker.pickerStyle(.segmented).fixedSize(horizontal: true, vertical: false)
      picker.pickerStyle(.menu).frame(maxWidth: .infinity)
    }
    .frame(width: 292).controlSize(.large)
  }

  private var picker: some View {
    Picker("Device", selection: $selection) {
      Text("This Mac").tag(nil as UUID?)
      ForEach(macs) { mac in
        Text(attention.contains(mac.id) ? "\(mac.name) · Transfer" : mac.name)
          .tag(Optional(mac.id))
      }
    }
    .labelsHidden().lineLimit(1).truncationMode(.middle)
  }
}

struct ConnectedMacControls: View {
  @ObservedObject var link: LinkModel
  let peer: TrustedPeer
  @State private var targetID: String?

  var body: some View {
    ViewThatFits(in: .vertical) {
      modules
      ScrollView { modules }.frame(height: 425)
    }
    .frame(width: 292).frame(maxHeight: 425).fixedSize(horizontal: false, vertical: true)
  }

  private var modules: some View {
    VStack(spacing: PanelView.spacing) {
      if let share = link.shares[peer.id], link.attention.contains(peer.id) {
        ShareCard(share: share)
      }
      if !peer.receiving { remote }
      if let share = link.shares[peer.id], !link.attention.contains(peer.id) {
        ShareCard(share: share)
      }
    }.frame(width: 292)
  }

  @ViewBuilder private var remote: some View {
    let targets = link.remote[peer.id] ?? []
    let displays = targets.filter { !$0.isSystemOutput }
    if let target = displays.first(where: { $0.id == targetID }) ?? displays.first {
      VStack(alignment: .leading, spacing: 6) {
        if displays.count > 1 {
          Picker("Display", selection: Binding(get: { target.id }, set: { targetID = $0 })) {
            ForEach(displays) { Text($0.name).tag($0.id) }
          }.labelsHidden().frame(maxWidth: .infinity).lineLimit(1).truncationMode(.middle)
        } else {
          Text(target.name).moduleTitle().help(target.name)
        }
        remoteSliders(target)
      }.panelCard()
    }
    if let output = targets.first(where: \.isSystemOutput) {
      VStack(alignment: .leading, spacing: 6) {
        Text(output.name).moduleTitle().lineLimit(1).truncationMode(.middle).help(output.name)
        remoteSliders(output)
      }.panelCard()
    }
    if targets.isEmpty {
      Text("No remote controls available yet.").supporting().panelCard()
    }
  }

  private func remoteSliders(_ target: RemoteLevels) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      if let value = target.brightness {
        ControlSlider(key: .brightness, value: value) {
          link.setRemote(peer, target, .brightness, $0)
        }
      }
      if let value = target.contrast {
        ControlSlider(key: .contrast, value: value) {
          link.setRemote(peer, target, .contrast, $0)
        }
      }
      if let value = target.volume {
        ControlSlider(key: .volume, value: value) { link.setRemote(peer, target, .volume, $0) }
          .accessibilityLabel(target.isSystemOutput ? "Sound volume" : "Monitor volume")
      }
      if let muted = target.muted {
        Toggle(
          target.isSystemOutput ? "Mute" : "Mute monitor",
          isOn: Binding(
            get: { muted }, set: { link.setRemote(peer, target, .mute, $0 ? 1 : 0) })
        )
        .toggleStyle(.switch).controlSize(.small)
      }
    }.id(target.id)
  }
}
