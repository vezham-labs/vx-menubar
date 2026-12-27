import AppKit
import LinkKit
import SwiftUI
import UniformTypeIdentifiers

struct ShareCard: View {
  @ObservedObject var share: LinkShare
  let secureInput: Bool
  @State private var targeted = false

  private var canDrop: Bool { !secureInput && share.ready }

  var body: some View {
    VStack(alignment: .leading, spacing: 7) {
      HStack {
        Label(title, systemImage: icon).moduleTitle()
        Spacer()
        if share.working { ProgressView().controlSize(.small) }
      }
      if let item = share.prepared {
        description(item.name, item.data.count)
        Text("Send to \(share.peer)?").supporting()
        actions("Send", action: share.offerPrepared)
      } else if let offer = share.offer {
        description(offer.name, offer.size)
        switch share.phase {
        case .pending:
          Text("From \(share.peer)").supporting()
          actions("Accept", cancel: "Decline", action: share.accept)
        case .offering, .sending, .receiving:
          HStack {
            if share.phase == .offering {
              Text("Waiting for acceptance…").supporting()
            } else {
              ProgressView(value: share.progress)
            }
            Spacer()
            Button("Cancel", action: share.cancel)
          }
        case .received:
          if !secureInput, let item = share.receivedItem {
            SharedDrag(item: item, canPublish: share.canPublish)
          }
          actions(offer.kind == .file ? "Save…" : "Copy", cancel: "Discard", action: share.useItem)
        default:
          Button("Done", action: share.cancel)
        }
      } else {
        HStack {
          Button("Send File…", systemImage: "folder", action: share.chooseFile)
          Button("Clipboard", systemImage: "doc.on.clipboard") {
            share.prepare { try await SharedItem.clipboard() }
          }
        }
        .disabled(!canDrop)
        if canDrop {
          Text(targeted ? "Release to review" : "Or drop one file, image or text here.")
            .supporting()
        }
      }
      if secureInput
        && (share.phase == .idle || share.phase == .pending || share.phase == .received)
      {
        Text("Secure Input is on for this Mac. Finish secure entry to continue.").supporting()
      }
      if !share.message.isEmpty { Text(share.message).supporting() }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .buttonStyle(.glass).controlSize(.small)
    .panelCard()
    .onDrop(of: canDrop ? [UTType.fileURL, .plainText, .image] : [], isTargeted: $targeted) {
      providers in
      canDrop && share.drop(providers)
    }
  }

  private func actions(_ label: String, cancel: String = "Cancel", action: @escaping () -> Void)
    -> some View
  {
    HStack {
      Button(cancel, action: share.cancel)
      Button(label, action: action).buttonStyle(.glassProminent).disabled(secureInput)
    }.disabled(share.working)
  }

  private func description(_ name: String, _ bytes: Int) -> some View {
    HStack {
      Text(name).lineLimit(1).truncationMode(.middle).help(name)
      Spacer()
      Text(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .binary))
        .foregroundStyle(.secondary).fixedSize()
    }.font(.callout)
  }

  private var title: String {
    switch share.phase {
    case .idle: "Send an item"
    case .pending: "Incoming item"
    case .offering, .sending: "Sending"
    case .receiving: "Receiving"
    case .sent: "Delivered"
    case .received: "Ready on this Mac"
    case .cancelled: "Transfer cancelled"
    case .failed: "Transfer failed"
    }
  }

  private var icon: String {
    switch share.phase {
    case .pending, .receiving, .received: "tray.and.arrow.down"
    case .failed, .cancelled: "exclamationmark.circle"
    case .sent: "checkmark.circle"
    default: "square.and.arrow.up"
    }
  }
}

extension LinkShare {
  func drop(_ providers: [NSItemProvider]) -> Bool {
    guard ready, providers.count == 1, let provider = providers.first else { return false }
    return prepare { try await SharedItem.load(provider) }
  }
}
