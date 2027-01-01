import SwiftData
import SwiftUI
import UniformTypeIdentifiers
import WiFiMapperCore

struct ProjectsView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \ProjectRecord.createdAt, order: .reverse) private var projects: [ProjectRecord]
    @State var path = NavigationPath()
    @State private var showNew = false
    @State private var importing = false
    @State private var importError: String?
    @ThemePalette private var palette

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if projects.isEmpty {
                    ContentUnavailableView {
                        Label("No projects yet", systemImage: "house.lodge")
                    } description: {
                        Text("A project is a building: map its floors, test Wi-Fi as you walk, and see where coverage drops.")
                    } actions: {
                        Button("New Project") { showNew = true }
                            .prominent()
                    }
                } else {
                    List {
                        ForEach(projects) { p in
                            NavigationLink(value: p) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(p.name).font(.headline)
                                    Text("\(p.floors.count) floor\(p.floors.count == 1 ? "" : "s") · \(p.createdAt.formatted(date: .abbreviated, time: .omitted))")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    if let a = p.address, !a.isEmpty {
                                        Text(a).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .contextMenu {
                                Button("Delete Project", systemImage: "trash", role: .destructive) { delete([p]) }
                            }
                        }
                        .onDelete { idx in delete(idx.map { projects[$0] }) }
                        .listRowBackground(palette.row)
                    }
                }
            }
            .themedPage()
            .navigationTitle("Projects")
            .navigationDestination(for: ProjectRecord.self) { ProjectDetailView(project: $0) }
            .navigationDestination(for: FloorRecord.self) { FloorDetailView(floor: $0) }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button("New Project", systemImage: "plus") { showNew = true }
                        Button("Import Project…", systemImage: "square.and.arrow.down") { importing = true }
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
            .sheet(isPresented: $showNew) { NewProjectSheet() }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
                do {
                    let url = try result.get()
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    let archive = try ProjectArchive.decode(try Data(contentsOf: url))
                    _ = ProjectRecord.importArchive(archive, into: context)
                    try context.save()
                } catch ProjectArchive.ImportError.newerFormat(_) {
                    importError = "This project was exported by a newer version of Glowfield."
                } catch {
                    importError = "Couldn't import: \(error.localizedDescription)"
                }
            }
            .alert("Import failed", isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(importError ?? "")
            }
        }
    }
}

extension ProjectsView {
    private func delete(_ gone: [ProjectRecord]) {
        for p in gone {
            for f in p.floors { FileStore.deleteFiles(for: f.id) }
            context.delete(p)
        }
        try? context.save()
    }
}

struct NewProjectSheet: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var address = ""

    var body: some View {
        NavigationStack {
            PageList {
                TextField("Name (e.g. Home, Office)", text: $name)
                TextField("Address (optional)", text: $address)
            }
            .navigationTitle("New Project")
            .inlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") {
                        let p = ProjectRecord(name: name.trimmingCharacters(in: .whitespaces),
                                              address: address.isEmpty ? nil : address)
                        context.insert(p)
                        let f = FloorRecord(name: "Ground floor", level: 0)
                        f.project = p
                        context.insert(f)
                        try? context.save()
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .presentationDetents([.medium])
    }
}

struct ProjectDetailView: View {
    @Environment(\.modelContext) private var context
    @Bindable var project: ProjectRecord
    @State private var showNewFloor = false
    @State private var subscribedText = ""

    var body: some View {
        PageList {
            Section("Floors") {
                ForEach(project.sortedFloors) { f in
                    NavigationLink(value: f) {
                        HStack {
                            Image(systemName: icon(for: f))
                                .foregroundStyle(.tint)
                                .frame(width: 28)
                            VStack(alignment: .leading) {
                                Text(f.name).font(.headline)
                                Text(summary(for: f)).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .contextMenu {
                        Button("Delete Floor", systemImage: "trash", role: .destructive) { delete([f]) }
                    }
                }
                .onDelete { idx in
                    let floors = project.sortedFloors
                    delete(idx.map { floors[$0] })
                }
                Button("Add Floor", systemImage: "plus") { showNewFloor = true }
            }

            Section {
                TextField("Name", text: $project.name)
                TextField("Address", text: Binding(get: { project.address ?? "" }, set: { project.address = $0.isEmpty ? nil : $0 }))
                HStack {
                    Text("Internet plan")
                    Spacer()
                    TextField("Mbps", text: $subscribedText)
                        .decimalKeyboard()
                        .labelsHidden()
                        .multilineTextAlignment(.trailing)
                        .frame(width: 100)
                        .onChange(of: subscribedText) { _, v in project.subscribedDownloadMbps = Double(v) }
                    Text("Mbps").foregroundStyle(.secondary)
                }
            } header: {
                Text("Details")
            } footer: {
                Text("Enter the download speed you pay for, and Insights will tell you whether Wi-Fi or the internet connection is the bottleneck.")
            }

            Section {
                NavigationLink {
                    ExportView(project: project)
                } label: {
                    Label("Export Report & Files", systemImage: "square.and.arrow.up")
                }
            }
        }
        .navigationTitle(project.name)
        .onAppear { subscribedText = project.subscribedDownloadMbps.map { String(Int($0)) } ?? "" }
        .onDisappear { try? context.save() }
        .sheet(isPresented: $showNewFloor) { NewFloorSheet(project: project) }
    }

    private func delete(_ floors: [FloorRecord]) {
        for f in floors {
            FileStore.deleteFiles(for: f.id)
            context.delete(f)
        }
        try? context.save()
    }

    private func icon(for f: FloorRecord) -> String {
        switch f.planKind {
        case .scanned: "cube.transparent"
        case .traced: "pencil.and.outline"
        case .image: "photo"
        case .none: "square.dashed"
        }
    }

    private func summary(for f: FloorRecord) -> String {
        let points = f.surveys.reduce(0) { $0 + $1.samples.filter { $0.kind == .point }.count }
        let kind: String = switch f.planKind {
        case .scanned: "\(f.plan.rooms.count) rooms scanned"
        case .traced: "Traced outline"
        case .image: "Floor plan image"
        case .none: "No plan yet"
        }
        return "\(kind) · \(points) test point\(points == 1 ? "" : "s")"
    }
}

struct NewFloorSheet: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    let project: ProjectRecord
    @State private var name = ""
    @State private var level = 1

    var body: some View {
        NavigationStack {
            PageList {
                TextField("Name (e.g. Upstairs, Basement)", text: $name)
                Stepper("Level \(level)", value: $level, in: -3...20)
            }
            .navigationTitle("New Floor")
            .inlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        let f = FloorRecord(name: name.isEmpty ? "Level \(level)" : name, level: level)
                        f.project = project
                        context.insert(f)
                        try? context.save()
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium])
        .onAppear { level = (project.floors.map(\.level).max() ?? -1) + 1 }
    }
}
