import AppKit
import SwiftUI

/// All tasks across every minutes file, with filters by status, owner, and due date.
struct MinutesTasksView: View {
    @ObservedObject var model: MinutesViewerModel
    @ObservedObject var store: ViewerStore

    enum StatusFilter: String, CaseIterable { case pending, done, all }
    enum DueFilter: String, CaseIterable { case all, overdue, thisWeek, noDue }
    enum Grouping: String, CaseIterable { case byDue, byMeeting }

    @State private var statusFilter: StatusFilter = .pending
    @State private var ownerFilter: String = "__all__"
    @State private var dueFilter: DueFilter = .all
    @State private var grouping: Grouping = .byDue
    @State private var searchText = ""
    @State private var copied = false

    private let t = ViewerText.t
    private let allOwnerKey = "__all__"
    private let ownerlessKey = "__ownerless__"

    struct FlatTask: Identifiable {
        let doc: MinutesDocument
        let ordinal: Int
        let entryIndex: Int
        let original: MinutesTask
        let task: MinutesTask

        var id: String { "\(doc.url.lastPathComponent)#\(ordinal)" }
        var bucket: MinutesDueDate.Bucket { MinutesDueDate.bucket(for: task.due, referenceDate: doc.date) }
        var isOverdue: Bool { MinutesDueDate.isOverdue(task.due, done: task.done, referenceDate: doc.date) }
        var isOwnerless: Bool { ViewerChecks.isOwnerless(task.owner) }
        var parsedDue: Date? { MinutesDueDate.parse(task.due, referenceDate: doc.date) }
    }

    private var allTasks: [FlatTask] {
        model.documents.flatMap { doc in
            store.resolvedTasks(in: doc).map { item in
                FlatTask(doc: doc, ordinal: item.ordinal, entryIndex: item.entryIndex,
                         original: item.original, task: item.task)
            }
        }
    }

    private var availableOwners: [String] {
        var seen = Set<String>()
        var list: [String] = []
        for item in allTasks {
            guard let owner = item.task.owner, !ViewerChecks.isOwnerless(owner) else { continue }
            let key = viewerFold(owner)
            if seen.insert(key).inserted { list.append(owner) }
        }
        return list.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    private var filteredTasks: [FlatTask] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return allTasks.filter { item in
            switch statusFilter {
            case .pending: if item.task.done { return false }
            case .done: if !item.task.done { return false }
            case .all: break
            }
            if ownerFilter == ownerlessKey {
                if !item.isOwnerless { return false }
            } else if ownerFilter != allOwnerKey {
                guard let owner = item.task.owner, viewerFold(owner) == viewerFold(ownerFilter) else { return false }
            }
            switch dueFilter {
            case .all: break
            case .overdue: if !item.isOverdue { return false }
            case .thisWeek: if item.bucket != .thisWeek { return false }
            case .noDue: if item.bucket != .noDue { return false }
            }
            if !q.isEmpty {
                let haystack = [item.task.text, item.task.owner ?? "", item.task.due ?? "", item.doc.shortName].joined(separator: " ")
                if haystack.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) == nil { return false }
            }
            return true
        }
    }

    var body: some View {
        let tasks = filteredTasks
        let pendingCount = allTasks.filter { !$0.task.done }.count
        let overdueCount = allTasks.filter { $0.isOverdue }.count
        let ownerlessCount = allTasks.filter { !$0.task.done && $0.isOwnerless }.count

        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header(pending: pendingCount, overdue: overdueCount, ownerless: ownerlessCount)
                filterBar
                Divider()

                if tasks.isEmpty {
                    ContentUnavailableView(
                        t("Nenhuma tarefa neste filtro", "No tasks match this filter"),
                        systemImage: "checklist",
                        description: Text(t("Ajuste os filtros acima ou grave uma nova reunião.", "Adjust the filters above or record a new meeting."))
                    )
                    .frame(maxWidth: .infinity)
                    .padding(.top, 36)
                } else if grouping == .byDue {
                    groupedByDue(tasks)
                } else {
                    groupedByMeeting(tasks)
                }
            }
            .frame(maxWidth: 780, alignment: .leading)
            .padding(.horizontal, 32)
            .padding(.vertical, 24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(ProsaTheme.canvas)
        .navigationTitle(t("Tarefas", "Tasks"))
        .toolbar {
            ToolbarItemGroup {
                Button {
                    ViewerExport.copyTaskList(
                        tasks.map { ($0.doc, $0.task) },
                        title: copyTitle
                    )
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
                } label: {
                    Label(copied ? t("Copiada", "Copied") : t("Copiar lista", "Copy List"),
                          systemImage: copied ? "checkmark" : "doc.on.doc")
                }
                .disabled(tasks.isEmpty)
                .help(t("Copiar as tarefas filtradas para colar no WhatsApp ou e-mail",
                        "Copy filtered tasks to paste into WhatsApp or email"))
            }
        }
    }

    private var copyTitle: String {
        if ownerFilter == ownerlessKey { return t("Tarefas sem dono", "Ownerless tasks") }
        if ownerFilter != allOwnerKey { return t("Tarefas — \(ownerFilter)", "Tasks — \(ownerFilter)") }
        return t("Tarefas das reuniões", "Meeting tasks")
    }

    private func header(pending: Int, overdue: Int, ownerless: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(t("Tarefas", "Tasks"))
                .font(.system(.title, design: .default, weight: .bold))
            HStack(spacing: 10) {
                Text("\(pending) \(pending == 1 ? t("pendente", "pending") : t("pendentes", "pending"))")
                    .foregroundStyle(.secondary)
                if overdue > 0 {
                    Button {
                        statusFilter = .pending
                        dueFilter = (dueFilter == .overdue) ? .all : .overdue
                    } label: {
                        ViewerChip(text: "\(overdue) \(overdue == 1 ? t("atrasada", "overdue") : t("atrasadas", "overdue"))",
                                   systemImage: "exclamationmark.circle", tint: .red)
                    }
                    .buttonStyle(.plain)
                }
                if ownerless > 0 {
                    Button {
                        statusFilter = .pending
                        ownerFilter = (ownerFilter == ownerlessKey) ? allOwnerKey : ownerlessKey
                    } label: {
                        ViewerChip(text: "\(ownerless) \(t("sem dono", "no owner"))",
                                   systemImage: "person.fill.questionmark", tint: .orange)
                    }
                    .buttonStyle(.plain)
                }
            }
            .font(.callout)
        }
    }

    private var filterBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Picker("", selection: $statusFilter) {
                    Text(t("Pendentes", "Pending")).tag(StatusFilter.pending)
                    Text(t("Feitas", "Done")).tag(StatusFilter.done)
                    Text(t("Todas", "All")).tag(StatusFilter.all)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 240)

                Picker(t("Pessoa", "Person"), selection: $ownerFilter) {
                    Text(t("Todas as pessoas", "All people")).tag(allOwnerKey)
                    Text(t("Sem dono", "No owner")).tag(ownerlessKey)
                    if !availableOwners.isEmpty {
                        Divider()
                        ForEach(availableOwners, id: \.self) { name in
                            Text(name).tag(name)
                        }
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 180)

                Picker(t("Prazo", "Due"), selection: $dueFilter) {
                    Text(t("Todos os prazos", "Any due date")).tag(DueFilter.all)
                    Text(t("Atrasadas", "Overdue")).tag(DueFilter.overdue)
                    Text(t("Esta semana", "This week")).tag(DueFilter.thisWeek)
                    Text(t("Sem prazo", "No due date")).tag(DueFilter.noDue)
                }
                .labelsHidden()
                .frame(maxWidth: 160)

                Spacer()

                Picker("", selection: $grouping) {
                    Text(t("Por prazo", "By due")).tag(Grouping.byDue)
                    Text(t("Por reunião", "By meeting")).tag(Grouping.byMeeting)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 190)
            }

            HStack(spacing: 8) {
                TextField(t("Filtrar tarefas por palavra…", "Filter tasks by keyword…"), text: $searchText)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 320)
                if ownerFilter != allOwnerKey || dueFilter != .all || !searchText.isEmpty {
                    Button(t("Limpar filtros", "Clear filters")) {
                        ownerFilter = allOwnerKey
                        dueFilter = .all
                        searchText = ""
                    }
                    .buttonStyle(.link)
                    .font(.callout)
                }
            }
        }
    }

    @ViewBuilder
    private func groupedByDue(_ tasks: [FlatTask]) -> some View {
        let sections: [(MinutesDueDate.Bucket, String, Color)] = [
            (.overdue, t("Atrasadas", "Overdue"), .red),
            (.thisWeek, t("Hoje e esta semana", "Today & this week"), .orange),
            (.upcoming, t("Próximas", "Upcoming"), .secondary),
            (.noDue, t("Sem prazo", "No due date"), .secondary),
        ]
        ForEach(sections, id: \.0) { bucket, title, color in
            let items = tasks.filter { $0.bucket == bucket }.sorted { a, b in
                if let da = a.parsedDue, let db = b.parsedDue, da != db { return da < db }
                return a.doc.date > b.doc.date
            }
            if !items.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Text(title).font(.headline).foregroundStyle(color)
                        Text("\(items.count)").font(.caption).foregroundStyle(.tertiary).monospacedDigit()
                    }
                    .padding(.top, 6)
                    ForEach(items) { item in
                        TaskListRow(item: item, model: model, store: store)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func groupedByMeeting(_ tasks: [FlatTask]) -> some View {
        let docs = model.documents.filter { doc in tasks.contains { $0.doc.url == doc.url } }
        ForEach(docs) { doc in
            let items = tasks.filter { $0.doc.url == doc.url }
            VStack(alignment: .leading, spacing: 8) {
                Button { model.open(doc.url, at: nil) } label: {
                    HStack(spacing: 6) {
                        Text(doc.shortName).font(.headline)
                        Text("(\(items.count))").font(.caption).foregroundStyle(.tertiary).monospacedDigit()
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                    }
                }
                .buttonStyle(.plain)
                .padding(.top, 6)
                ForEach(items) { item in
                    TaskListRow(item: item, model: model, store: store)
                }
            }
        }
    }
}

private struct TaskListRow: View {
    let item: MinutesTasksView.FlatTask
    @ObservedObject var model: MinutesViewerModel
    @ObservedObject var store: ViewerStore
    @State private var editing = false
    @State private var hovering = false
    private let t = ViewerText.t

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Button {
                store.toggleTaskDone(ordinal: item.ordinal, original: item.original, in: item.doc)
            } label: {
                Image(systemName: item.task.done ? "checkmark.square.fill" : "square")
                    .foregroundStyle(item.task.done ? ProsaTheme.accent : Color.secondary)
            }
            .buttonStyle(.plain)
            .help(item.task.done ? t("Marcar como pendente", "Mark as pending") : t("Marcar como feita", "Mark as done"))

            VStack(alignment: .leading, spacing: 5) {
                viewerInline(item.task.text)
                    .strikethrough(item.task.done)
                    .foregroundStyle(item.task.done ? .secondary : .primary)

                HStack(spacing: 6) {
                    if let owner = item.task.owner, !ViewerChecks.isOwnerless(owner) {
                        ViewerChip(text: owner, systemImage: "person")
                    } else {
                        ViewerChip(text: t("Sem dono", "No owner"), systemImage: "exclamationmark.triangle", tint: .orange)
                    }
                    if let due = item.task.due, !due.isEmpty {
                        ViewerChip(text: due, systemImage: "calendar", tint: item.isOverdue ? .red : .orange)
                    }
                    Button {
                        model.open(item.doc.url, at: item.task.time, entry: item.entryIndex)
                    } label: {
                        Text(item.doc.date.viewerText(.dateTime.day().month(.abbreviated)))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.link)
                    .help(t("Abrir a ata desta reunião", "Open this meeting's minutes"))

                    if let time = item.task.time {
                        let canPlay = !MinutesAudioPlayer.tracks(for: item.doc.url).isEmpty
                        TimeLink(time: time, canPlay: canPlay,
                                 onGo: { model.open(item.doc.url, at: time) },
                                 onPlay: { model.open(item.doc.url, at: time, play: true) })
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button { editing = true } label: {
                Image(systemName: "pencil")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .opacity(hovering || editing ? 1 : 0.35)
            .help(t("Editar tarefa, responsável ou prazo", "Edit task, owner, or due date"))
            .popover(isPresented: $editing) {
                TaskEditorPopover(
                    original: item.original,
                    current: item.task,
                    hasEdit: store.hasTaskEdit(ordinal: item.ordinal, in: item.doc),
                    suggestions: store.participantSuggestions(in: item.doc),
                    onSave: { text, owner, due in
                        store.updateTask(ordinal: item.ordinal, original: item.original, text: text, owner: owner, due: due, in: item.doc)
                    },
                    onReset: {
                        store.resetTask(ordinal: item.ordinal, in: item.doc)
                    },
                    onDismiss: { editing = false }
                )
            }
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 8)
        .background(hovering ? Color(nsColor: .quaternaryLabelColor).opacity(0.18) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
        .onHover { hovering = $0 }
        .contextMenu {
            Button(item.task.done ? t("Marcar como pendente", "Mark as Pending") : t("Marcar como feita", "Mark as Done")) {
                store.toggleTaskDone(ordinal: item.ordinal, original: item.original, in: item.doc)
            }
            Button(t("Editar tarefa…", "Edit Task…")) { editing = true }
            Divider()
            Button(t("Abrir a ata", "Open Minutes")) { model.open(item.doc.url, at: item.task.time, entry: item.entryIndex) }
        }
    }
}
