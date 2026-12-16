import AppKit
import SwiftUI

/// Every decision and task of the 7 days ending today (or `model.weeksBack` weeks before), grouped by meeting.
/// Built from the files, on this Mac, without the AI.
struct MinutesWeekView: View {
    @ObservedObject var model: MinutesViewerModel
    @ObservedObject var store: ViewerStore
    @State private var copied = false
    private let t = ViewerText.t

    private var calendar: Calendar { Calendar.current }
    private var today: Date { calendar.startOfDay(for: Date()) }
    private var end: Date { calendar.date(byAdding: .day, value: -7 * model.weeksBack, to: today) ?? today }
    private var start: Date { calendar.date(byAdding: .day, value: -6, to: end) ?? end.addingTimeInterval(-6 * 86_400) }
    private var endExclusive: Date { calendar.date(byAdding: .day, value: 1, to: end) ?? end.addingTimeInterval(86_400) }

    var body: some View {
        let meetings = model.documents
            .filter { $0.date >= start && $0.date < endExclusive }
            .sorted { $0.date != $1.date ? $0.date > $1.date : $0.url.lastPathComponent > $1.url.lastPathComponent }
        let decisionCount = meetings.reduce(0) { $0 + $1.decisions.count }
        let taskCount = meetings.reduce(0) { $0 + $1.tasks.count }
        let rangeTitle = (start..<end).formatted(.interval.day().month(.abbreviated).year().locale(MeetingLanguage.locale))

        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(rangeTitle)
                        .font(.system(.title, design: .default, weight: .bold))
                    Text(summaryLine(meetings: meetings.count, decisions: decisionCount, tasks: taskCount))
                        .foregroundStyle(.secondary)
                }
                .padding(.bottom, 4)

                if meetings.isEmpty {
                    ContentUnavailableView(t("Nenhuma reunião nestes 7 dias", "No meetings in these 7 days"),
                                           systemImage: "calendar",
                                           description: Text(t("Use as setas para ver a semana anterior.", "Use the arrows to see the week before.")))
                        .frame(maxWidth: .infinity)
                        .padding(.top, 40)
                }
                ForEach(meetings) { doc in
                    WeekMeetingCard(doc: doc, model: model, store: store)
                }
            }
            .frame(maxWidth: 760, alignment: .leading)
            .padding(.horizontal, 32)
            .padding(.vertical, 24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(ProsaTheme.canvas)
        .toolbar {
            ToolbarItemGroup {
                Button {
                    ViewerExport.copyWeekSummary(meetings: meetings, rangeTitle: rangeTitle, store: store)
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
                } label: {
                    Label(copied ? t("Copiado", "Copied") : t("Copiar semana", "Copy Week"),
                          systemImage: copied ? "checkmark" : "doc.on.doc")
                }
                .disabled(meetings.isEmpty)
                .help(t("Copiar decisões e tarefas da semana", "Copy this week's decisions and tasks"))

                Button { move(by: 1) } label: {
                    Label(t("Semana anterior", "Previous Week"), systemImage: "chevron.left")
                }
                .help(t("Semana anterior (⌘[)", "Previous week (⌘[)"))
                .keyboardShortcut("[", modifiers: .command)
                Button(t("Hoje", "Today")) { model.weeksBack = 0 }
                    .disabled(model.weeksBack == 0)
                    .help(t("Os 7 dias até hoje", "The 7 days ending today"))
                Button { move(by: -1) } label: {
                    Label(t("Semana seguinte", "Next Week"), systemImage: "chevron.right")
                }
                .help(t("Semana seguinte (⌘])", "Next week (⌘])"))
                .keyboardShortcut("]", modifiers: .command)
                .disabled(model.weeksBack == 0)
            }
        }
        .navigationTitle(t("Semana", "Week"))
    }

    private func move(by weeks: Int) {
        model.weeksBack = max(0, model.weeksBack + weeks)
    }

    private func summaryLine(meetings: Int, decisions: Int, tasks: Int) -> String {
        func count(_ n: Int, _ one: String, _ many: String) -> String { "\(n) \(n == 1 ? one : many)" }
        return [
            count(meetings, t("reunião", "meeting"), t("reuniões", "meetings")),
            count(decisions, t("decisão", "decision"), t("decisões", "decisions")),
            count(tasks, t("tarefa", "task"), t("tarefas", "tasks")),
        ].joined(separator: " · ")
    }
}

/// One meeting of the week: when, what it was about, its decisions and tasks.
struct WeekMeetingCard: View {
    let doc: MinutesDocument
    @ObservedObject var model: MinutesViewerModel
    @ObservedObject var store: ViewerStore
    private let t = ViewerText.t

    var body: some View {
        let decisions = doc.decisions
        let tasks = store.resolvedTasks(in: doc)
        let canPlay = !MinutesAudioPlayer.tracks(for: doc.url).isEmpty

        VStack(alignment: .leading, spacing: 8) {
            Button { model.open(doc.url, at: nil) } label: {
                HStack(alignment: .firstTextBaseline) {
                    Text(doc.date, format: .dateTime.weekday(.wide).day().month(.wide))
                        .font(.headline)
                    Text(doc.date, format: .dateTime.hour().minute())
                        .foregroundStyle(.secondary).monospacedDigit()
                    Spacer()
                    if let duration = doc.duration {
                        Label(duration, systemImage: "clock").font(.caption).foregroundStyle(.tertiary).monospacedDigit()
                    }
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(t("Abrir a ata", "Open the minutes"))

            if !doc.excerpt.isEmpty {
                Text(doc.excerpt).font(.callout).foregroundStyle(.secondary).lineLimit(2)
            }

            if decisions.isEmpty && tasks.isEmpty {
                Text(t("Sem decisões nem tarefas registradas.", "No decisions or tasks recorded."))
                    .font(.callout).italic().foregroundStyle(.tertiary)
            }

            if !decisions.isEmpty {
                sectionTitle(t("Decisões", "Decisions"))
                ForEach(decisions, id: \.index) { decision in
                    itemRow(time: decision.time, canPlay: canPlay) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Image(systemName: "checkmark.seal").foregroundStyle(.green)
                            viewerInline(decision.text).frame(maxWidth: .infinity, alignment: .leading)
                            if let time = decision.time { timeLabel(time) }
                        }
                    }
                }
            }

            if !tasks.isEmpty {
                sectionTitle(t("Tarefas", "Tasks"))
                ForEach(tasks, id: \.ordinal) { item in
                    let task = item.task
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Button {
                            store.toggleTaskDone(ordinal: item.ordinal, original: item.original, in: doc)
                        } label: {
                            Image(systemName: task.done ? "checkmark.square.fill" : "square")
                                .foregroundStyle(task.done ? ProsaTheme.accent : Color.secondary)
                        }
                        .buttonStyle(.plain)
                        .help(task.done ? t("Marcar como pendente", "Mark as pending") : t("Marcar como feita", "Mark as done"))

                        itemRow(time: task.time, canPlay: canPlay) {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                VStack(alignment: .leading, spacing: 4) {
                                    viewerInline(task.text)
                                        .strikethrough(task.done)
                                        .foregroundStyle(task.done ? .secondary : .primary)
                                    HStack(spacing: 6) {
                                        if let owner = task.owner, !ViewerChecks.isOwnerless(owner) {
                                            ViewerChip(text: owner, systemImage: "person")
                                        } else {
                                            ViewerChip(text: t("Sem dono", "No owner"), systemImage: "exclamationmark.triangle", tint: .orange)
                                        }
                                        if let due = task.due, !due.isEmpty {
                                            let overdue = MinutesDueDate.isOverdue(due, done: task.done, referenceDate: doc.date)
                                            ViewerChip(text: due, systemImage: "calendar", tint: overdue ? .red : .orange)
                                        }
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                if let time = task.time { timeLabel(time) }
                            }
                        }
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ProsaTheme.surface, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(ProsaTheme.border))
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).padding(.top, 4)
    }

    /// A decision or task: clicking it opens the meeting at its time (or at the top).
    private func itemRow<Content: View>(time: String?, canPlay: Bool, @ViewBuilder content: () -> Content) -> some View {
        Button { model.open(doc.url, at: time) } label: {
            content().contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(time == nil ? t("Abrir a ata", "Open the minutes") : t("Abrir a ata neste momento", "Open the minutes at this moment"))
        .contextMenu {
            Button(t("Abrir a ata", "Open the Minutes")) { model.open(doc.url, at: time) }
            if canPlay, let time {
                Button(t("Ouvir daqui", "Listen from Here")) { model.open(doc.url, at: time, play: true) }
            }
        }
    }

    private func timeLabel(_ time: String) -> some View {
        Text(time)
            .font(.caption.monospacedDigit())
            .padding(.horizontal, 6).padding(.vertical, 1)
            .background(ProsaTheme.accent.opacity(0.12), in: Capsule())
            .foregroundStyle(ProsaTheme.accent)
    }
}
