import SwiftUI

struct Comparison: View {
    let anchor: Shot
    let sources: [String: Library]
    @Binding var review: Review
    @Environment(\.dismiss) private var dismiss
    @State private var group = ""
    @State private var peer = ""
    @State private var zoom = 1.0
    @State private var x = 0.0
    @State private var y = 0.0
    @GestureState private var drag = CGSize.zero

    private var active: String { anchor.groups.contains(group) ? group : anchor.groups.first ?? "" }
    private var peers: [Shot] {
        review.shots.filter { $0.id != anchor.id && $0.groups.contains(active) }.sorted { $0.id < $1.id }
    }

    var body: some View {
        let others = peers
        let right = others.first(where: { $0.id == peer }) ?? others.first
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Compare").font(.title2.bold())
                Picker("Group", selection: Binding(get: { active }, set: { group = $0; peer = ""; reset() })) {
                    ForEach(anchor.groups, id: \.self) { Text($0) }
                }.frame(width: 180)
                if let right {
                    Picker("Compare with", selection: Binding(get: { right.id }, set: { peer = $0; reset() })) {
                        ForEach(others) { Text($0.id).tag($0.id) }
                    }.lineLimit(1).truncationMode(.middle)
                }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Text(active.hasPrefix("Exact") ? "These files have identical bytes." :
                    "Similar to the group representative. Check details before choosing what to keep.")
            if let right {
                HStack(spacing: 16) {
                    pane(anchor)
                    pane(right).id(right.id)
                }
            }
            HStack {
                Label("Linked zoom", systemImage: "link")
                Slider(value: $zoom, in: 1...6, step: 0.25).accessibilityLabel("Linked zoom")
                Text(zoom, format: .percent).monospacedDigit()
                Slider(value: $x, in: -1...1) { Text("Horizontal") }.disabled(zoom == 1)
                Slider(value: $y, in: -1...1) { Text("Vertical") }.disabled(zoom == 1)
                Button("Reset", action: reset)
            }
            Text("Drag either image when zoomed. Keepers are removed from the staging list. You can protect more than one.")
                .foregroundStyle(.secondary)
        }.padding(20).frame(minWidth: 820, idealWidth: 1000, minHeight: 520, idealHeight: 650)
    }

    private func reset() { zoom = 1; x = 0; y = 0 }

    private func pane(_ shot: Shot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(shot.name).font(.headline).lineLimit(1).truncationMode(.middle)
            Text(shot.parent).lineLimit(1).truncationMode(.middle).help(shot.id).textSelection(.enabled)
            GeometryReader { proxy in
                let width = CGFloat(shot.thumbnail.width)
                let height = CGFloat(shot.thumbnail.height)
                let scale = min(proxy.size.width / width, proxy.size.height / height) * CGFloat(zoom)
                let dx = max(0, (width * scale - proxy.size.width) / 2)
                let dy = max(0, (height * scale - proxy.size.height) / 2)
                if let source = sources[shot.parent] {
                    Preview(shot: shot, library: source)
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .scaleEffect(zoom)
                        .offset(x: min(dx, max(-dx, (CGFloat(x) + drag.width) * dx)),
                                y: min(dy, max(-dy, (CGFloat(y) + drag.height) * dy)))
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .clipped().contentShape(Rectangle())
                        .gesture(DragGesture().updating($drag) { value, state, _ in
                            state = CGSize(width: dx > 0 ? value.translation.width / dx : 0,
                                           height: dy > 0 ? value.translation.height / dy : 0)
                        }.onEnded { value in
                            if dx > 0 { x = min(1, max(-1, x + Double(value.translation.width / dx))) }
                            if dy > 0 { y = min(1, max(-1, y + Double(value.translation.height / dy))) }
                        })
                }
            }.background(Color(nsColor: .underPageBackgroundColor))
            Text("\(sizeText([shot])) • Modified \(shot.stamp.modified.formatted())")
            HStack {
                Toggle("Keeper", isOn: Binding(get: { review.keepers.contains(shot.id) },
                                               set: { review.protect(shot, $0) }))
                    .toggleStyle(.button).accessibilityLabel("Keep \(shot.id)")
                Spacer()
                StageCheck(shot: shot, review: $review)
            }
        }.frame(maxWidth: .infinity)
    }
}

struct StageCheck: View {
    let shot: Shot
    @Binding var review: Review
    var body: some View {
        Toggle("Stage for Trash", isOn: Binding(get: { review.selected.contains(shot.id) },
                                                set: { review.select(shot, $0) }))
            .toggleStyle(.checkbox).disabled(review.keepers.contains(shot.id))
            .accessibilityLabel("Stage \(shot.id) for Trash")
    }
}

struct RescueSheet: View {
    let shot: Shot
    let source: Library
    @Environment(\.dismiss) private var dismiss
    @State private var findings: [String]?
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Links and dates").font(.title2.bold())
            Text(shot.id).textSelection(.enabled)
            Text("On-device text recognition can make mistakes. Select and copy useful text before moving the file. Nothing opens or saves automatically.")
            if let problem { Text(problem) }
            else if let findings {
                if findings.isEmpty { Text("No web links or dates detected.") }
                List(findings, id: \.self) { value in Text(verbatim: value).textSelection(.enabled) }
            } else { ProgressView("Reading this image locally…") }
            Spacer()
            HStack { Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.cancelAction) }
        }.padding(20).frame(width: 520, height: 390)
            .task {
                let item = shot, library = source
                do { findings = try await Task.detached { try Rescue.read(item, from: library) }.value }
                catch { problem = error.localizedDescription }
            }
    }
}

struct BacklogSheet: View {
    @State var draft: Scope
    let review: Review
    let sources: [String: Library]
    let apply: (Scope) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Folder backlog").font(.title2.bold())
            Text("Uncheck folders to exclude them. Counts reflect the last scan. Applying changes clears staging and keepers.")
            List(draft.folders, id: \.path) { url in
                let files = review.shots.filter { $0.parent == url.path }
                let staged = files.filter { review.selected.contains($0.id) }
                Toggle(isOn: Binding(get: { !draft.excluded.contains(url.path) }, set: { included in
                    if included { draft.excluded.remove(url.path) }
                    else { draft.excluded.insert(url.path) }
                })) {
                    VStack(alignment: .leading) {
                        Text(url.path)
                        Text(sources[url.path] == nil ? "Not scanned or unavailable" :
                                "\(files.count) files • \(sizeText(files)) total • \(sizeText(staged)) staged")
                            .foregroundStyle(.secondary)
                    }
                }.padding(.vertical, 4)
            }
            TextField("Exclude filenames containing…", text: $draft.pattern)
            Text("One case-insensitive phrase across included folders. Subfolders and hidden files are always skipped.")
                .foregroundStyle(.secondary)
            Text("Staged estimate: \(sizeText(review.chosen)). File sizes can overstate savings for shared data. Moving to Trash does not immediately free space.")
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Apply and Rescan") { apply(draft) }
                    .disabled(draft.folders.allSatisfy { draft.excluded.contains($0.path) })
            }
        }.padding(20).frame(width: 610, height: 450)
    }
}
