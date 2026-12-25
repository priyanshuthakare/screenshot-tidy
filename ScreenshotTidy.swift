import SwiftUI
import AppKit

@main
struct ScreenshotTidyApp: App {
    var body: some Scene {
        Window("Screenshot Tidy", id: "review") {
            Workspace().frame(minWidth: 900, minHeight: 560)
        }.defaultSize(width: 1100, height: 720)
    }
}

private enum Filter: String, CaseIterable {
    case all = "All", old = "Old", exact = "Exact", similar = "Similar", selected = "Selected"
}

private enum Order: String, CaseIterable {
    case date = "Oldest first", size = "Largest first", name = "Filename"
    case exact = "Exact group", similar = "Similar group"
}

private enum Panel: String, Identifiable {
    case stage, results, skipped, compare, rescue, backlog
    var id: String { rawValue }
}

func sizeText(_ shots: [Shot]) -> String {
    ByteCountFormatter.string(fromByteCount: shots.reduce(Int64(0)) { $0 + $1.stamp.bytes },
                              countStyle: .file)
}

private struct Workspace: View {
    @State private var scope = Scope()
    @State private var sources: [String: Library] = [:]
    @State private var detail: Shot?
    @State private var batch: Batch?
    @State private var confirming = false
    @State private var review = Review()
    @State private var focus: String?
    @State private var days = 90
    @State private var filter = Filter.all
    @State private var order = Order.date
    @State private var query = ""
    @State private var busy: String?
    @State private var errorText: String?
    @State private var panel: Panel?
    @State private var results: [Report] = []

    private var visible: [Shot] {
        let cutoff = Calendar.current.date(byAdding: .day, value: -days, to: Date()) ?? Date()
        return review.shots.filter { shot in
            guard query.isEmpty || shot.name.localizedCaseInsensitiveContains(query) else { return false }
            switch filter {
            case .all: return true
            case .old: return shot.stamp.modified <= cutoff
            case .exact: return shot.exact != nil
            case .similar: return shot.similar != nil
            case .selected: return review.selected.contains(shot.id)
            }
        }.sorted { a, b in
            switch order {
            case .date where a.stamp.modified != b.stamp.modified: return a.stamp.modified < b.stamp.modified
            case .size where a.stamp.bytes != b.stamp.bytes: return a.stamp.bytes > b.stamp.bytes
            case .exact where a.exact != b.exact: return (a.exact ?? Int.max) < (b.exact ?? Int.max)
            case .similar where a.similar != b.similar: return (a.similar ?? Int.max) < (b.similar ?? Int.max)
            case .name where a.name != b.name: return a.name < b.name
            default: return a.id < b.id
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if !scope.folders.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Button { panel = .backlog } label: {
                            Label("Backlog • \(sources.count) folders", systemImage: "folder")
                        }
                        Text("\(review.shots.count) files • \(sizeText(review.shots)) total")
                        if !scope.pattern.isEmpty { Text("Excluding “\(scope.pattern)”").lineLimit(1) }
                        Spacer()
                        Button("Add Folders…") { pick(add: true) }
                            .help("Rescan with the current filters and clear staging and keepers")
                    }
                    HStack {
                        Toggle("Include other images", isOn: Binding(get: { scope.allImages }, set: { include in
                            var next = scope
                            next.allImages = include
                            scan(next)
                        })).help("Rescan visible PNG, JPEG and HEIC files and clear selection")
                        Text("Default names start with Screenshot or Screen Shot, then YYYY-MM-DD at …")
                            .foregroundStyle(.secondary)
                    }
                    controls
                }.padding().disabled(busy != nil)
                Divider()
                content
                Divider()
                footer
            } else {
                VStack(spacing: 14) {
                    Image(systemName: "rectangle.on.rectangle").font(.system(size: 48)).foregroundStyle(.secondary)
                    Text("Review your screenshots").font(.largeTitle.bold())
                    Text("Choose folders to compare screenshots on this Mac.\nNothing is selected until you check it.")
                        .multilineTextAlignment(.center)
                    Button("Choose Folder…", action: choose).buttonStyle(.borderedProminent).controlSize(.large)
                    Text("PNG, JPEG and HEIC • No subfolders or hidden files").foregroundStyle(.secondary)
                }.padding(32).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .toolbar {
            Button(action: choose) { Label("Choose Folder…", systemImage: "folder") }
                .keyboardShortcut("o").help("Choose Folder (⌘O)").disabled(busy != nil)
            Button { scan(scope) } label: {
                Label("Rescan", systemImage: "arrow.clockwise")
            }.keyboardShortcut("r").help("Rescan and clear selection (⌘R)")
                .disabled(scope.folders.isEmpty || busy != nil)
        }
        .sheet(item: $panel) { kind in sheet(kind) }
    }

    private var controls: some View {
        HStack {
            Picker("Show", selection: $filter) {
                ForEach(Filter.allCases, id: \.self) { Text($0.rawValue) }
            }.pickerStyle(.segmented).labelsHidden().frame(maxWidth: 350)
            Stepper("Old: modified ≥ \(days) days ago", value: $days, in: 1...3650)
                .fixedSize()
            Spacer()
            Picker("Sort", selection: $order) {
                ForEach(Order.allCases, id: \.self) { Text($0.rawValue) }
            }.labelsHidden().frame(width: 138)
            TextField("Filter filenames", text: $query).frame(minWidth: 114, maxWidth: 200)
        }
    }

    @ViewBuilder private var content: some View {
        if let busy {
            ProgressView(busy).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let errorText {
            VStack(spacing: 10) {
                Label("Couldn’t read this folder", systemImage: "exclamationmark.triangle").font(.title2)
                Text(errorText)
                Text("Check folder access or choose another folder.")
                Button("Choose Folder…", action: choose)
            }.padding().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            let rows = visible
            if rows.isEmpty {
                VStack(spacing: 12) {
                    Text(review.shots.isEmpty ? "No readable images matched" : "No matching files").font(.title2)
                    if review.shots.isEmpty {
                        Text("Check the name filter and folder access. Only visible PNG, JPEG and HEIC files are reviewed.")
                    } else {
                        Button("Clear Filters") { query = ""; filter = .all }
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HSplitView {
                    List(selection: $focus) {
                        ForEach(rows) { shot in
                            HStack(spacing: 10) {
                                check(shot).labelsHidden()
                                Image(decorative: shot.thumbnail, scale: 1).resizable().scaledToFit()
                                    .frame(width: 74, height: 54)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(shot.name).font(.headline).lineLimit(1).truncationMode(.middle)
                                    if sources.count > 1 {
                                        Text(shot.parent).lineLimit(1).truncationMode(.middle).help(shot.parent)
                                    }
                                    Text("\(sizeText([shot])) • \(shot.stamp.modified.formatted())")
                                        .foregroundStyle(.secondary)
                                    HStack {
                                        if review.keepers.contains(shot.id) { Label("Keeper", systemImage: "shield") }
                                        if let n = shot.exact { Label("Exact \(n)", systemImage: "equal.square") }
                                        if let n = shot.similar { Label("Similar \(n)", systemImage: "square.on.square") }
                                    }.font(.callout)
                                }
                            }.padding(.vertical, 5).tag(shot.id)
                        }
                    }.frame(minWidth: 380, idealWidth: 490)
                    VStack(spacing: 12) {
                        if let shot = rows.first(where: { $0.id == focus }), let library = sources[shot.parent] {
                            Preview(shot: shot, library: library).id(shot.id)
                            Text(shot.name).font(.headline).textSelection(.enabled)
                            Text(shot.url.path).foregroundStyle(.secondary).textSelection(.enabled)
                            Text("\(sizeText([shot])) • Modified \(shot.stamp.modified.formatted())")
                            HStack {
                                if !shot.groups.isEmpty {
                                    Button("Compare…") { detail = shot; panel = .compare }
                                        .keyboardShortcut("k")
                                }
                                Button("Find Links & Dates…") { detail = shot; panel = .rescue }
                                    .help("Run local OCR on this image only")
                            }
                            if review.keepers.contains(shot.id) {
                                Button("Release Keeper") { review.protect(shot, false) }
                            } else {
                                check(shot).keyboardShortcut("x", modifiers: [.command, .shift])
                                    .help("Toggle staging for this preview (⇧⌘X)")
                            }
                        } else {
                            Spacer()
                            Label("Choose a row to preview", systemImage: "eye")
                            Spacer()
                        }
                        Divider()
                        Text("Exact matches have identical bytes. Similar groups are suggestions and can include unrelated images.")
                            .foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }.padding().frame(minWidth: 300, maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
    }

    private func check(_ shot: Shot) -> some View {
        StageCheck(shot: shot, review: $review)
    }

    private var footer: some View {
        HStack {
            Text("\(review.shots.count) files • \(review.selected.count) staged (\(sizeText(review.chosen)))")
                .monospacedDigit()
            if !review.issues.isEmpty {
                Button("\(review.issues.count) skipped") { panel = .skipped }
            }
            if !results.isEmpty { Button("Trash Results") { panel = .results } }
            Spacer()
            Button("Clear Staging") { review.selected.removeAll() }.disabled(review.selected.isEmpty)
            Button {
                panel = .stage
            } label: { Label("Review Staged…", systemImage: "trash") }
                .disabled(review.selected.isEmpty)
        }.padding(12).disabled(busy != nil)
    }

    @ViewBuilder private func sheet(_ kind: Panel) -> some View {
        switch kind {
        case .compare:
            if let detail { Comparison(anchor: detail, sources: sources, review: $review) }
        case .rescue:
            if let detail, let source = sources[detail.parent] { RescueSheet(shot: detail, source: source) }
        case .backlog:
            BacklogSheet(draft: scope, review: review, sources: sources) { updated in
                panel = nil
                scan(updated)
            }
        case .stage:
            staging
        case .results, .skipped:
            VStack(alignment: .leading, spacing: 14) {
                let entries = kind == .results ? results : review.issues
                Text(kind == .results ? "Trash results" : "Skipped files").font(.title2.bold())
                if kind == .results {
                    Text("To restore a file, open Trash in Finder, select the file and choose File → Put Back.")
                }
                List(entries) { entry in
                    Label {
                        VStack(alignment: .leading) {
                            Text(entry.name).bold()
                            Text(entry.message)
                        }.textSelection(.enabled)
                    } icon: { Image(systemName: entry.moved ? "checkmark.circle" : "exclamationmark.triangle") }
                }
                HStack { Spacer(); Button("Done") { panel = nil }.keyboardShortcut(.defaultAction) }
            }
            .padding(20).frame(width: 540, height: 400)
        }
    }

    private var staging: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Review staged files").font(.title2.bold())
            Text("\(review.chosen.count) files • \(sizeText(review.chosen)) estimated size, including checked files hidden by filters. Trash still occupies space.")
            if !review.missingGroups.isEmpty {
                Label("Choose a keeper in Compare for each flagged group before continuing.", systemImage: "shield")
            }
            List(review.chosen) { shot in
                VStack(alignment: .leading, spacing: 5) {
                    Text(shot.id).textSelection(.enabled)
                    Text(sizeText([shot])).foregroundStyle(.secondary)
                    ForEach(shot.groups, id: \.self) { group in
                        let kept = review.shots.filter { review.keepers.contains($0.id) && $0.groups.contains(group) }
                        Text(kept.isEmpty ? "\(group) • Needs keeper" :
                                "\(group) • Keeping \(kept.map(\.id).joined(separator: ", "))")
                    }
                    HStack {
                        Button("Remove from staging") { review.select(shot, false) }
                        if !shot.groups.isEmpty {
                            Button("Compare…") { detail = shot; panel = .compare }
                        }
                        Button("Find Links & Dates…") { detail = shot; panel = .rescue }
                    }.buttonStyle(.borderless)
                }.padding(.vertical, 5)
            }
            HStack {
                Button("Back") { panel = nil }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Continue…") {
                    batch = Batch(review, sources: sources)
                    confirming = batch != nil
                }.disabled(!review.canConfirm)
            }
        }.padding(20).frame(width: 640, height: 480)
            .alert("Move \(batch?.items.count ?? 0) files to Trash?", isPresented: $confirming) {
                Button("Cancel", role: .cancel) { batch = nil }.keyboardShortcut(.defaultAction)
                Button("Move to Trash", role: .destructive) { confirm() }
            } message: {
                Text("\(sizeText(batch?.items ?? [])) total. Restore moved files from Finder?s Trash using Put Back.")
            }
    }

    private func choose() { pick(add: false) }

    private func pick(add: Bool) {
        let picker = NSOpenPanel()
        picker.canChooseFiles = false
        picker.canChooseDirectories = true
        picker.allowsMultipleSelection = true
        picker.resolvesAliases = false
        picker.prompt = add ? "Add Folders" : "Review Folders"
        if picker.runModal() == .OK, !picker.urls.isEmpty {
            var next = add ? scope : Scope()
            next.add(picker.urls)
            scan(next)
        }
    }

    private func scan(_ next: Scope) {
        scope = next
        sources = [:]
        review = Review()
        detail = nil
        batch = nil
        focus = nil
        filter = .all
        query = ""
        errorText = nil
        busy = "Comparing images on this Mac…"
        Task { @MainActor in
            let pair = await Task.detached(priority: .userInitiated) { next.load() }.value
            sources = pair.1
            review = pair.0
            if sources.isEmpty {
                errorText = review.issues.first?.message ?? "All folders are excluded. Open Backlog to include a folder."
            }
            busy = nil
        }
    }

    private func confirm() {
        guard let snapshot = batch, busy == nil else { return }
        panel = nil
        batch = nil
        busy = "Checking files and moving them to Trash…"
        Task { @MainActor in
            results = await Task.detached(priority: .userInitiated) { snapshot.execute() }.value
            let moved = Set(results.filter(\.moved).map(\.name))
            review.shots.removeAll { moved.contains($0.id) }
            review.selected.removeAll()
            review.group()
            focus = nil
            busy = nil
            panel = .results
        }
    }
}

struct Preview: View {
    let shot: Shot
    let library: Library
    @State private var image: CGImage?
    @State private var failure: String?

    var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: 1).resizable().scaledToFit()
                    .accessibilityLabel("Preview of \(shot.id)")
            } else if let failure { Text(failure) }
            else { ProgressView("Loading preview…") }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
            .task {
                do {
                    let source = library, item = shot
                    image = try await Task.detached { try source.preview(item) }.value
                } catch { failure = error.localizedDescription }
            }
    }
}
