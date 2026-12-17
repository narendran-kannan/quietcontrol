import QuietControlAutomation
import SwiftUI
import WidgetKit

private let widgetKind = "QuietControlWidget"

struct QuietControlWidgetEntry: TimelineEntry {
  let date: Date
  let snapshot: WidgetSnapshot?
}

struct QuietControlWidgetProvider: TimelineProvider {
  func placeholder(in context: Context) -> QuietControlWidgetEntry {
    QuietControlWidgetEntry(
      date: Date(),
      snapshot: WidgetSnapshot(
        deviceName: "QuietComfort Ultra",
        batteryPercent: 80,
        connected: true,
        mode: .aware,
        timestamp: Date()
      )
    )
  }

  func getSnapshot(
    in context: Context,
    completion: @escaping @Sendable (QuietControlWidgetEntry) -> Void
  ) {
    if context.isPreview {
      completion(placeholder(in: context))
      return
    }
    let snapshot = FileWidgetSnapshotStore.defaultStore().load()
    completion(QuietControlWidgetEntry(date: Date(), snapshot: snapshot))
  }

  func getTimeline(
    in context: Context,
    completion: @escaping @Sendable (Timeline<QuietControlWidgetEntry>) -> Void
  ) {
    let snapshot = FileWidgetSnapshotStore.defaultStore().load()
    let now = Date()
    let entry = QuietControlWidgetEntry(date: now, snapshot: snapshot)
    let next = Calendar.current.date(byAdding: .minute, value: 15, to: now)
      ?? now.addingTimeInterval(15 * 60)
    completion(Timeline(entries: [entry], policy: .after(next)))
  }
}

struct QuietControlWidgetView: View {
  @Environment(\.widgetFamily) private var family
  let entry: QuietControlWidgetEntry

  var body: some View {
    let presentation = WidgetSnapshotPresentation.make(snapshot: entry.snapshot)
    Group {
      if family == .systemSmall {
        smallLayout(presentation)
      } else {
        mediumLayout(presentation)
      }
    }
    .widgetURL(presentation.deepLinkURL)
    .containerBackground(for: .widget) {
      Color.clear
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(presentation.accessibilityLabel))
  }

  private func smallLayout(_ presentation: WidgetSnapshotPresentation) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 4) {
        Image(systemName: "headphones")
          .font(.caption)
          .foregroundStyle(.secondary)
        Spacer(minLength: 2)
        Text(presentation.batteryText)
          .font(.caption.monospacedDigit().weight(.semibold))
      }
      Spacer(minLength: 2)
      Text(presentation.deviceText)
        .font(.callout.weight(.semibold))
        .lineLimit(1)
        .minimumScaleFactor(0.75)
      Text(presentation.statusText)
        .font(.caption2)
        .foregroundStyle(.secondary)
        .lineLimit(1)
      HStack(spacing: 4) {
        Image(systemName: presentation.modeSystemImage)
          .font(.caption)
          .foregroundStyle(.secondary)
        Text(presentation.modeText)
          .font(.caption.weight(.medium))
          .lineLimit(1)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
  }

  private func mediumLayout(_ presentation: WidgetSnapshotPresentation) -> some View {
    HStack(alignment: .top, spacing: 12) {
      VStack(alignment: .leading, spacing: 4) {
        HStack(spacing: 5) {
          Image(systemName: "headphones")
            .font(.caption)
            .foregroundStyle(.secondary)
          Text(presentation.deviceText)
            .font(.headline)
            .lineLimit(1)
        }
        Text(presentation.statusText)
          .font(.caption)
          .foregroundStyle(.secondary)
        Spacer(minLength: 2)
        Text(presentation.batteryDetailText)
          .font(.caption)
          .foregroundStyle(.secondary)
      }
      Spacer(minLength: 4)
      VStack(alignment: .trailing, spacing: 4) {
        Text(presentation.batteryText)
          .font(.title2.monospacedDigit().weight(.semibold))
        HStack(spacing: 4) {
          Image(systemName: presentation.modeSystemImage)
            .font(.caption)
            .foregroundStyle(.secondary)
          Text(presentation.modeText)
            .font(.callout.weight(.medium))
            .lineLimit(1)
        }
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
  }
}

struct QuietControlWidget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: widgetKind, provider: QuietControlWidgetProvider()) { entry in
      QuietControlWidgetView(entry: entry)
    }
    .configurationDisplayName("QuietControl")
    .description("Shows your headphones' confirmed listening mode and battery.")
    .supportedFamilies([.systemSmall, .systemMedium])
  }
}

@main
struct QuietControlWidgetBundle: WidgetBundle {
  var body: some Widget {
    QuietControlWidget()
  }
}
