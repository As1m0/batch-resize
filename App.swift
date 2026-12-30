import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class Model: ObservableObject {
    @Published var items: [Item] = [] { didSet { reset() } }
    @Published var settings = Settings() {
        didSet {
            guard settings != oldValue else { return }
            reset()
            UserDefaults.standard.set(try? JSONEncoder().encode(settings), forKey: "settings")
        }
    }
    @Published var skipped = 0
    @Published var loading = false
    @Published var running: Task<Void, Never>?
    /// The batch being exported or just finished; kept so the list shows real results, not a new preview.
    @Published var batch: [Planned]?
    @Published var results: [URL: String?] = [:]

    private var lastLoad: Task<Void, Never>?

    var failures: Int { results.values.filter { $0 != nil }.count }

    init() {
        if let data = UserDefaults.standard.data(forKey: "settings"), let saved = try? JSONDecoder().decode(Settings.self, from: data) {
            settings = saved
        }
    }

    private func reset() { batch = nil; results = [:] }

    /// Finder's right-click replaces the list; dropping or choosing adds to it.
    func load(_ urls: [URL], replacing: Bool = false) {
        let previous = lastLoad
        lastLoad = Task {
            await previous?.value // one at a time, so a slow first part can't overwrite the next
            await running?.value
            loading = true
            let found = await Task.detached { urls.compactMap(Item.init) }.value
            loading = false
            skipped = (replacing ? 0 : skipped) + urls.count - found.count
            var seen = Set<URL>()
            items = ((replacing ? [] : items) + found).filter { seen.insert($0.url).inserted }
                .sorted { $0.url.path.localizedStandardCompare($1.url.path) == .orderedAscending }
        }
    }

    func start() {
        guard running == nil else { return }
        let batch = plan(items, settings), settings = settings
        results = [:]
        self.batch = batch
        running = Task {
            await exportAll(batch, settings) { url, error in
                await MainActor.run { self.results[url] = .some(error) }
            }
            running = nil
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    @MainActor let model = Model()

    @MainActor private var lastSender: pid_t?, lastDelivery = Date.distantPast

    /// One right-click can arrive as two deliveries: macOS sends files tagged as downloaded separately from the rest.
    /// Both come from the same `open` process, so the second adds to the first instead of replacing it.
    func application(_ app: NSApplication, open urls: [URL]) {
        let sender = NSAppleEventManager.shared().currentAppleEvent?
            .attributeDescriptor(forKeyword: AEKeyword(keySenderPIDAttr))?.int32Value
        // Finder and the Dock keep the same number for every selection, so for running apps the timing has to decide.
        let sameSelection = sender != nil && sender == lastSender
            && (NSRunningApplication(processIdentifier: sender!) == nil || Date().timeIntervalSince(lastDelivery) < 3)
        model.load(urls, replacing: !sameSelection)
        lastSender = sender
        lastDelivery = Date()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool { true }

    /// Closing or quitting mid-export lets the batch finish first.
    func applicationShouldTerminate(_ app: NSApplication) -> NSApplication.TerminateReply {
        guard let running = model.running else { return .terminateNow }
        Task { @MainActor in
            await running.value
            if model.failures > 0 {
                let alert = NSAlert()
                alert.messageText = "\(model.failures) of \(model.results.count) images couldn't be exported"
                alert.informativeText = model.results.compactMap { url, error in error.map { "\(url.lastPathComponent): \($0)" } }
                    .sorted().prefix(10).joined(separator: "\n")
                alert.runModal()
            }
            app.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

@main
struct BatchResizeApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        Window("Batch Resize", id: "main") { ContentView(model: delegate.model) }
            .defaultSize(width: 960, height: 640)
    }
}

struct ContentView: View {
    @ObservedObject var model: Model
    @State private var choosingImages = false
    @State private var selection = Set<URL>()

    var body: some View {
        let rows = model.batch ?? plan(model.items, model.settings)
        let problem = model.settings.problem
            ?? (rows.contains { $0.output == nil } ? "This rename leaves some images without a name." : nil)

        HStack(spacing: 0) {
            SettingsForm(s: $model.settings)
                .frame(width: 330)
                .disabled(model.running != nil)
            Divider()
            VStack(spacing: 0) {
                if rows.isEmpty { empty } else { table(rows) }
                Divider()
                footer(rows, problem)
            }
        }
        .frame(minWidth: 780, minHeight: 480)
        .dropDestination(for: URL.self) { urls, _ in model.load(urls); return true }
        .fileImporter(isPresented: $choosingImages, allowedContentTypes: [.image], allowsMultipleSelection: true) {
            if case .success(let urls) = $0 { model.load(urls) }
        }
    }

    private var empty: some View {
        ContentUnavailableView {
            Label(model.loading ? "Reading images…" : "No images yet", systemImage: "photo.on.rectangle")
        } description: {
            Text("Drop images here, or select them in Finder, right-click and choose Quick Actions → Batch Resize.")
        } actions: {
            Button("Choose Images…") { choosingImages = true }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func table(_ rows: [Planned]) -> some View {
        Table(rows, selection: $selection) {
            TableColumn("Original") { row in
                HStack(spacing: 6) {
                    status(row)
                    name(row.item.url.lastPathComponent)
                }
            }
            TableColumn("New name") { row in
                if let error = model.results[row.id] ?? nil {
                    Text(error).foregroundStyle(.red).lineLimit(1).help(error)
                } else if let output = row.output {
                    name(output.lastPathComponent)
                } else {
                    Text("No name").foregroundStyle(.red)
                }
            }
            TableColumn("Pixels") { row in
                Text(verbatim: row.width == row.item.width && row.height == row.item.height
                     ? "\(row.width) × \(row.height)"
                     : "\(row.item.width) × \(row.item.height) → \(row.width) × \(row.height)")
                    .monospacedDigit().foregroundStyle(.secondary)
            }
            .width(min: 90, ideal: 190)
        }
        .onDeleteCommand {
            guard model.running == nil else { return }
            model.items.removeAll { selection.contains($0.url) }
        }
    }

    private func name(_ text: String) -> some View { Text(verbatim: text).lineLimit(1).truncationMode(.middle).help(text) }

    @ViewBuilder private func status(_ row: Planned) -> some View {
        if let result = model.results[row.id] {
            Image(systemName: result == nil ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(result == nil ? .green : .red)
                .accessibilityLabel(result == nil ? "Exported" : "Failed")
        }
    }

    private func footer(_ rows: [Planned], _ problem: String?) -> some View {
        HStack {
            if model.running != nil {
                ProgressView(value: Double(model.results.count), total: Double(max(1, rows.count))).frame(width: 140)
            }
            Text(message(rows, problem)).foregroundStyle(problem == nil ? Color.secondary : .red).lineLimit(2)
            Spacer()
            if let running = model.running {
                Button("Cancel") { running.cancel() }.keyboardShortcut(.cancelAction)
            } else {
                if let done = rows.first(where: { model.results[$0.id] == .some(nil) })?.output {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([done]) }
                }
                if !rows.isEmpty { Button("Add Images…") { choosingImages = true } }
            }
            Button("Export") { model.start() }
                .keyboardShortcut(.defaultAction)
                .disabled(rows.isEmpty || problem != nil || model.running != nil || model.loading)
        }
        .padding(12)
    }

    private func message(_ rows: [Planned], _ problem: String?) -> String {
        if let problem { return problem }
        let done = model.results.count, saved = done - model.failures
        let skipped = model.skipped == 0 ? "" : "\(model.skipped) skipped (not readable images)"
        if model.running != nil { return "\(done) of \(rows.count)" }
        if model.batch != nil {
            return "\(saved) of \(rows.count) exported" + (model.failures > 0 ? ", \(model.failures) failed" : "")
                + (skipped.isEmpty ? "" : ", " + skipped)
        }
        let count = rows.isEmpty ? "" : rows.count == 1 ? "1 image" : "\(rows.count) images"
        return [count, skipped].filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

struct SettingsForm: View {
    @Binding var s: Settings
    @State private var choosingFolder = false

    var body: some View {
        Form {
            Section {
                TextField("Width", text: $s.width, prompt: Text("Auto"))
                TextField("Height", text: $s.height, prompt: Text("Auto"))
                Toggle("Stretch to exact size", isOn: $s.stretch).disabled(!both)
                Toggle("Don't enlarge smaller images", isOn: $s.noEnlarge).disabled(s.stretch && both)
            } header: { Text("Size in pixels") } footer: {
                caption(both ? (s.stretch ? "Proportions may change." : "Images fit inside this size and keep their proportions.")
                        : "Leave a field empty to keep proportions, or both to keep the size.")
            }

            Section {
                Picker("Format", selection: $s.format) {
                    ForEach(Format.allCases, id: \.self) { Text($0.rawValue.uppercased()) }
                }
                .pickerStyle(.segmented)
                if s.format == .jpg {
                    LabeledContent("Quality") {
                        Slider(value: $s.quality, in: 0.1...1).accessibilityLabel("Quality")
                        Text(s.quality, format: .percent.precision(.fractionLength(0))).monospacedDigit().frame(width: 42, alignment: .trailing)
                    }
                }
            } footer: { caption("Images already in this format and size are copied without re-compressing.") }

            Section("Rename") {
                Picker("Method", selection: $s.mode) {
                    ForEach(RenameMode.allCases, id: \.self) { Text($0.rawValue) }
                }
                switch s.mode {
                case .affix:
                    TextField("Prefix", text: $s.prefix)
                    TextField("Suffix", text: $s.suffix)
                case .number:
                    TextField("Name", text: $s.base)
                    startField
                case .date: startField
                case .barcode:
                    caption("00000096385074- T1-100000003 becomes 96385074. Names that don't start with a 13 or 14-digit code stay the same.")
                case .regex:
                    TextField("Find", text: $s.find, prompt: Text(verbatim: #"IMG_(\d+)"#)).fontDesign(.monospaced)
                    TextField("Replace", text: $s.replace, prompt: Text(verbatim: "photo-$1")).fontDesign(.monospaced)
                    caption("Applies to the name without its extension. $1 inserts the first group.")
                case .keep, .dimensions, .clean: EmptyView()
                }
            }

            Section("Save to") {
                LabeledContent(s.folder?.lastPathComponent ?? "“Resized” folder beside each original") {
                    Button("Choose…") { choosingFolder = true }
                }
                .help(s.folder?.path ?? "")
                if s.folder != nil { Button("Use “Resized” folder instead") { s.folder = nil } }
            }
        }
        .formStyle(.grouped)
        .autocorrectionDisabled()
        .fileImporter(isPresented: $choosingFolder, allowedContentTypes: [.folder]) {
            if case .success(let url) = $0 { s.folder = url }
        }
    }

    private var both: Bool { !s.width.isEmpty && !s.height.isEmpty }
    private var startField: some View {
        TextField("Start at", value: Binding { s.start } set: { s.start = min(max($0, 0), 1_000_000) }, format: .number.grouping(.never))
    }
    private func caption(_ text: String) -> some View { Text(text).font(.caption).foregroundStyle(.secondary) }
}
