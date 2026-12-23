import AppKit
import SwiftUI

@MainActor
final class PulseDashboardController: NSObject, NSWindowDelegate {
  private var window: NSWindow?
  private weak var pulse: PulseModel?

  func show(_ model: PanelModel) {
    if window == nil {
      pulse = model.pulse
      let view = PulseDashboard(model: model, pulse: model.pulse, link: model.link)
      let panel = NSWindow(contentViewController: NSHostingController(rootView: view))
      panel.styleMask = [.titled, .closable, .miniaturizable, .resizable]
      panel.title = "Pulse"
      panel.isReleasedWhenClosed = false
      panel.contentMinSize = NSSize(width: 880, height: 510)
      let screen = NSScreen.main?.visibleFrame.size ?? NSSize(width: 1200, height: 800)
      panel.setContentSize(
        NSSize(width: min(1100, screen.width - 40), height: min(740, screen.height - 64)))
      panel.center()
      panel.setFrameAutosaveName("Pulse Dashboard")
      panel.delegate = self
      window = panel
    }
    pulse?.start(.dashboard)
    NSApp.activate(ignoringOtherApps: true)
    if window?.isMiniaturized == true { window?.deminiaturize(nil) }
    window?.makeKeyAndOrderFront(nil)
  }

  func windowDidMiniaturize(_ notification: Notification) { pulse?.stop(.dashboard) }
  func windowDidDeminiaturize(_ notification: Notification) { pulse?.start(.dashboard) }

  func windowWillClose(_ notification: Notification) {
    window?.delegate = nil
    window = nil
    pulse?.stop(.dashboard)
    pulse = nil
  }
}

private struct PulseDashboard: View {
  let model: PanelModel
  @ObservedObject var pulse: PulseModel
  @ObservedObject var link: LinkModel

  var body: some View {
    VStack(spacing: 0) {
      PulseLidControl(session: model.lidOverride, compact: true)
        .padding(.horizontal, 16)
      dashboard
    }
    .frame(minWidth: 880, minHeight: 510)
  }

  private var dashboard: some View {
    GeometryReader { size in
      if let frame = pulse.frame {
        ScrollView {
          GlassEffectContainer(spacing: 4) {
            VStack(spacing: 12) {
              HStack(alignment: .top, spacing: 12) {
                VStack(spacing: 8) {
                  PulseSummary(
                    frame: frame, history: pulse.history, minimumHeight: PulseTiles.rowHeight)
                  if let battery = frame.snapshot.batteries?.first, let percent = battery.percent {
                    PulseBattery(
                      battery: battery, percent: percent, frame: frame, history: pulse.history,
                      minimumHeight: PulseTiles.rowHeight)
                  }
                }.frame(width: min(364, max(312, size.size.width * 0.32)))
                PulseTiles(
                  frame: frame, history: pulse.history, lag: model.lag,
                  linked: !link.online.isEmpty, networkColors: model.networkColors, dashboard: true
                )
              }
              PulseProcessList(
                processes: frame.processes,
                // Two tile rows, their gaps, window insets and process controls.
                visibleRows: max(5, Int((size.size.height - 2 * PulseTiles.rowHeight - 148) / 28)),
                dashboard: true
              )
            }.padding(16)
          }
        }
        .scrollBounceBehavior(.basedOnSize)
      } else {
        VStack(spacing: 12) {
          PulseLowLagRecovery(lag: model.lag, linked: !link.online.isEmpty)
          ProgressView("Reading this Mac…").frame(maxWidth: .infinity, maxHeight: .infinity)
        }.padding(16)
      }
    }
  }
}
