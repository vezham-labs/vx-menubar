import SwiftUI

struct PulseRecentActivity: View {
  @ObservedObject var totals: PulseTotals
  let openClean: () -> Void
  @State private var selected = PulseMaintenanceRecord.Kind.cleaned
  @State private var price = ""
  @State private var expanded = false
  @State private var editing = false
  @State private var space = ""
  @State private var apps = ""
  @State private var optimizations = ""
  @State private var invalid = false

  var body: some View {
    let values = totals.values
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 4) {
        metric(.cleaned, amount(values))
        metric(.apps, values.apps?.formatted() ?? "—")
        metric(.optimized, values.optimizations?.formatted() ?? "—")
      }
      if let last = values.history(.cleaned).first {
        HStack {
          Text("last clean")
          Spacer()
          Text(last.date, format: .dateTime.month().day().hour().minute())
        }.font(.caption).foregroundStyle(.secondary)
      }
      DisclosureGroup(isExpanded: $expanded) {
        VStack(alignment: .leading, spacing: 7) {
          if editing {
            editor
          } else {
            history(values)
            Text(
              "Panel stores these totals locally. Open Recent Mole sessions in Clean to include verified app removals and optimizations."
            )
            .font(.caption).foregroundStyle(.secondary)
            if values.partial {
              Text("Some cleanup sizes were incomplete.").font(.caption).foregroundStyle(.secondary)
            }
            HStack {
              Button("Open Clean", action: openClean)
              Spacer()
              Button(values.hasStartingValues ? "Edit totals" : "Set starting totals") {
                price = NSDecimalNumber(decimal: values.rate).stringValue
                space = values.startingGB
                apps = values.apps.map(String.init) ?? ""
                optimizations = values.optimizations.map(String.init) ?? ""
                invalid = false
                editing = true
              }
            }.buttonStyle(.glass).controlSize(.small)
          }
        }.padding(.top, 5)
      } label: {
        Label(
          expanded ? selected.title : "Maintenance history",
          systemImage: "chart.bar"
        )
        .fontWeight(.semibold)
        .help("Review and edit totals saved on this Mac")
      }
    }
    .font(.callout)
    .fixedSize(horizontal: false, vertical: true)
    .padding(.horizontal, 14).padding(.vertical, 10)
    .panelGlass(in: PanelView.cardShape, interactive: false)
    .onChange(of: expanded) { editing = false }
    .onDisappear { expanded = false }
  }

  @ViewBuilder private var editor: some View {
    Text(
      "Enter space cleaned before Panel and current counts. Blank fields clear the starting values."
    )
    .font(.caption).foregroundStyle(.secondary)
    field("Prior cleanup (GB)", text: $space)
    field("Apps removed", text: $apps)
    field("Optimizations", text: $optimizations)
    field("Storage price (USD/GB)", text: $price)
    Text("Set the price to 0 to hide the estimate.").font(.caption).foregroundStyle(.secondary)
    if invalid { Text("Check the size, price and whole-number counts.").font(.caption) }
    HStack {
      Spacer()
      Button("Cancel") { editing = false }.buttonStyle(.glass)
      Button("Save") {
        invalid = !totals.setStarting(
          spaceGB: space, apps: apps, optimizations: optimizations, price: price)
        if !invalid { editing = false }
      }.buttonStyle(.glassProminent)
    }.controlSize(.small)
  }

  private func amount(_ values: PulseTotals.Values) -> String {
    guard let total = values.total else { return "—" }
    if total == 0 { return values.partial ? "—" : "0 B" }
    return ByteCountFormatter.string(fromByteCount: Int64(total), countStyle: .decimal)
      + (values.partial ? "+" : "")
  }

  private func field(_ label: String, text: Binding<String>) -> some View {
    HStack {
      Text(label)
      Spacer()
      TextField(label, text: text).labelsHidden()
        .multilineTextAlignment(.trailing).frame(width: 110)
        .accessibilityLabel(Text(label))
    }
  }

  @ViewBuilder private func history(_ values: PulseTotals.Values) -> some View {
    let items = values.history(selected)
    if selected == .cleaned, let value = values.estimatedValue {
      Text("Estimated storage value \(value.formatted(.currency(code: "USD")))")
        .fontWeight(.medium)
      Text(
        "Uses \(values.rate.formatted(.currency(code: "USD").precision(.fractionLength(2...4)))) per GB. Repeated cleanups can free the same space."
      )
      .font(.caption).foregroundStyle(.secondary)
    }
    if items.isEmpty {
      Text("No recorded sessions yet.").foregroundStyle(.secondary)
    } else {
      ScrollView {
        VStack(spacing: 4) {
          ForEach(items) { item in
            HStack {
              Text(item.date, format: .dateTime.year().month().day().hour().minute())
              Spacer()
              if item.kind == .cleaned {
                Text(
                  item.partial && item.amount == 0
                    ? "unmeasured"
                    : ByteCountFormatter.string(
                      fromByteCount: Int64(clamping: item.amount), countStyle: .decimal)
                      + (item.partial ? "+" : ""))
              } else {
                Text(item.amount.formatted())
              }
            }.accessibilityElement(children: .combine)
          }
        }
      }.frame(height: CGFloat(min(5, items.count)) * 21)
        .font(.caption).monospacedDigit()
    }
  }

  private func metric(_ kind: PulseMaintenanceRecord.Kind, _ value: String) -> some View {
    Button {
      let close = expanded && selected == kind
      selected = kind
      expanded = !close
    } label: {
      VStack(spacing: 2) {
        Text(value).font(.headline).lineLimit(1).minimumScaleFactor(0.75).monospacedDigit()
        Text(kind.rawValue).font(.caption)
          .foregroundStyle(expanded && selected == kind ? Color.accentColor : .secondary)
      }.frame(maxWidth: .infinity).contentShape(Rectangle())
    }.buttonStyle(.plain).disabled(editing)
      .accessibilityLabel("\(value) \(kind.rawValue)")
      .help("Show \(kind.rawValue) history")
  }
}
