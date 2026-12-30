import MoEKit
import SwiftUI
import UIKit
import WidgetKit

struct MoEEntry: TimelineEntry {
    let date: Date
    let waiting: Int
    let working: Int
    let pages: Int
    let titles: [String]
}

struct MoEProvider: TimelineProvider {
    func placeholder(in context: Context) -> MoEEntry {
        MoEEntry(date: Date(), waiting: 1, working: 1, pages: 12, titles: ["Fix the failing build", "Read the notes"])
    }

    func getSnapshot(in context: Context, completion: @escaping (MoEEntry) -> Void) {
        completion(entry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<MoEEntry>) -> Void) {
        let next = Calendar.current.date(byAdding: .minute, value: 30, to: Date()) ?? Date().addingTimeInterval(1_800)
        completion(Timeline(entries: [entry()], policy: .after(next)))
    }

    private func entry() -> MoEEntry {
        let store = SharedStore(directory: FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.com.olivermikkola.moe") ?? FileManager.default.temporaryDirectory)
        guard let snapshot = store.loadSnapshot() else {
            return MoEEntry(date: Date(), waiting: 0, working: 0, pages: 0, titles: [])
        }
        return MoEEntry(
            date: Date(),
            waiting: snapshot.waitingCount,
            working: snapshot.workingCount,
            pages: snapshot.pages.count,
            titles: snapshot.threads
                .filter { $0.pendingApproval != nil || $0.isBusy }
                .prefix(3)
                .map(\.title)
        )
    }
}

struct MoEWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: MoEEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(.primary)
                    .frame(width: 18, height: 18)
                    .overlay(Text("M").font(.system(size: 10, weight: .bold, design: .serif)).foregroundStyle(.background))
                Text("MoE")
                    .font(.system(.caption, design: .serif).weight(.semibold))
                Spacer()
                Text(entry.date, style: .time)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            switch family {
            case .systemSmall:
                small
            case .systemLarge:
                large
            default:
                medium
            }
            Spacer(minLength: 0)
        }
        .containerBackground(for: .widget) { Color(.systemBackground) }
        .widgetURL(URL(string: entry.waiting > 0 ? "moe://approvals" : "moe://chats"))
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(entry.waiting)")
                .font(.system(size: 34, weight: .bold, design: .rounded))
                .foregroundStyle(entry.waiting > 0 ? Color.orange : .primary)
            Text(entry.waiting > 0 ? "waiting for you" : "nothing waiting")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("\(entry.working) working · \(entry.pages) pages")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private var medium: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(entry.waiting)")
                    .font(.system(size: 36, weight: .bold, design: .rounded))
                    .foregroundStyle(entry.waiting > 0 ? Color.orange : .primary)
                Text("waiting").font(.caption).foregroundStyle(.secondary)
            }
            Divider()
            VStack(alignment: .leading, spacing: 4) {
                if entry.titles.isEmpty {
                    Text("No run needs you.").font(.caption).foregroundStyle(.secondary)
                } else {
                    ForEach(entry.titles.prefix(3), id: \.self) { title in
                        Text(title).font(.caption).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                Text("\(entry.working) working · \(entry.pages) pages")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var large: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading) {
                    Text("\(entry.waiting)").font(.system(size: 40, weight: .bold, design: .rounded))
                        .foregroundStyle(entry.waiting > 0 ? Color.orange : .primary)
                    Text("waiting for you").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                VStack(alignment: .trailing) {
                    Text("\(entry.working)").font(.title2.bold())
                    Text("working").font(.caption).foregroundStyle(.secondary)
                }
            }
            Divider()
            if entry.titles.isEmpty {
                Text("Open MoE to start a run.").font(.subheadline).foregroundStyle(.secondary)
            } else {
                ForEach(entry.titles, id: \.self) { title in
                    HStack(spacing: 6) {
                        Circle().fill(Color.orange).frame(width: 5, height: 5)
                        Text(title).font(.subheadline).lineLimit(1)
                    }
                }
            }
            Spacer(minLength: 0)
            Text("\(entry.pages) library pages")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }
}

struct MoEWidget: Widget {
    let kind = "MoE"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: MoEProvider()) { entry in
            MoEWidgetView(entry: entry)
        }
        .configurationDisplayName("MoE")
        .description("What is waiting, what is working, and how many pages you have.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

@main
struct MoEWidgets: WidgetBundle {
    var body: some Widget {
        MoEWidget()
    }
}
