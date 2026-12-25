import CoreNFC
import Network
import SwiftUI
import TapPonyKit
import UIKit

enum Palette {
    static let charcoal = Color(red: 0x15 / 255, green: 0x18 / 255, blue: 0x1D / 255)
    static let surface = Color(red: 0x1E / 255, green: 0x22 / 255, blue: 0x29 / 255)
    static let blue = Color(red: 0x2F / 255, green: 0x7B / 255, blue: 0xFF / 255)
    static let blueLight = Color(red: 0x7F / 255, green: 0xB0 / 255, blue: 0xFF / 255)
    static let ok = Color(red: 0x46 / 255, green: 0xD1 / 255, blue: 0x7F / 255)
    static let fail = Color(red: 0xF0 / 255, green: 0x57 / 255, blue: 0x5D / 255)
    static let warn = Color(red: 0xE2 / 255, green: 0xA5 / 255, blue: 0x4A / 255)
}

enum AppTab: Hashable {
    case scan, profiles, tags, history, settings
}

@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    let profiles = ProfileStore()
    let settings = AppSettings()
    let rules = RulesStore()
    let tags = TagsStore()
    let feedback = Feedback()
    let engine: ScanEngine
    let history: HistoryStore
    let queue: OfflineQueue
    lazy var scanner = ScanController(model: self)

    @Published var tab: AppTab = .scan

    private let pathMonitor = NWPathMonitor()

    private init() {
        engine = ScanEngine(settings: settings)
        history = HistoryStore(db: Database.shared, settings: settings)
        queue = OfflineQueue(db: Database.shared, history: history, profiles: profiles)
        queue.engine = engine
        // Flush the queue whenever the network comes back while the app is running.
        pathMonitor.pathUpdateHandler = { path in
            guard path.status == .satisfied else { return }
            Task { @MainActor in AppModel.shared.queue.kick() }
        }
        pathMonitor.start(queue: DispatchQueue(label: "com.tappony.app.path"))
        #if DEBUG
        if DemoSeed.isActive { DemoSeed.run(self) }
        #endif
    }

    var activeProfile: Profile? {
        profiles.profiles.first { $0.id == settings.activeProfileId } ?? profiles.profiles.first
    }

    /// tappony://scan[?profile=<id>]: select that profile if it exists, show the
    /// Scan tab and start a read. Used by the Control Center control, widgets,
    /// Home Screen shortcuts and other apps.
    func open(_ url: URL) {
        if Self.isLaunchLink(url) {
            launch(url, records: [])
            return
        }
        guard url.scheme?.lowercased() == "tappony", url.host?.lowercased() == "scan" else { return }
        // A read already running keeps its profile; the link then only brings up the Scan tab.
        guard !scanner.reading, !scanner.batchOn else {
            tab = .scan
            return
        }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        if let id = items.first(where: { $0.name == "profile" })?.value, profiles.profile(id) != nil {
            settings.activeProfileId = id
        }
        tab = .scan
        pendingScan = true
        if UIApplication.shared.applicationState == .active { runPendingScan() }
    }

    /// https://tappony.app/t/?k=<token>: from background tag reading (with the
    /// tag's NDEF message) or a universal link opened anywhere else.
    static func isLaunchLink(_ url: URL) -> Bool {
        // url.path drops the trailing slash ("/t/?k=" gives "/t"); the percent-encoded form keeps it.
        url.scheme?.lowercased() == "https" && url.host?.lowercased() == "tappony.app"
            && url.path(percentEncoded: true).hasPrefix("/t/")
    }

    func launch(_ url: URL, records: [NdefRecord]) {
        tab = .scan
        scanner.launch(link: url.absoluteString, records: records)
    }

    /// The NSUserActivity iOS hands over after the user taps the notification
    /// for a background tag read, or opens a universal link.
    func continueActivity(_ activity: NSUserActivity) {
        guard let url = activity.webpageURL, Self.isLaunchLink(url) else { return }
        // A universal link that didn't come from a tag carries a placeholder
        // record with an empty TNF; drop it so the link itself becomes the record.
        let records = activity.ndefMessagePayload.records.filter { $0.typeNameFormat != .empty }.map {
            NdefRecord(tnf: Int($0.typeNameFormat.rawValue), type: [UInt8]($0.type), id: [UInt8]($0.identifier), payload: [UInt8]($0.payload))
        }
        launch(url, records: records)
    }

    /// Core NFC only starts once the app is active, so a link that arrives
    /// during launch waits for the scene to become active.
    private var pendingScan = false

    func runPendingScan() {
        guard pendingScan else { return }
        pendingScan = false
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard let self, !self.scanner.batchOn else { return }
            self.scanner.scan()
        }
    }
}

@main
struct TapPonyApp: App {
    @StateObject private var model = AppModel.shared
    @StateObject private var settings = AppModel.shared.settings
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            TabView(selection: $model.tab) {
                ScanView()
                    .tabItem { Label("Scan", systemImage: "wave.3.right") }
                    .tag(AppTab.scan)
                ProfilesView()
                    .tabItem { Label("Profiles", systemImage: "slider.horizontal.3") }
                    .tag(AppTab.profiles)
                TagsView()
                    .tabItem { Label("Tags", systemImage: "tag") }
                    .tag(AppTab.tags)
                HistoryView()
                    .tabItem { Label("History", systemImage: "clock.arrow.circlepath") }
                    .tag(AppTab.history)
                SettingsView()
                    .tabItem { Label("Settings", systemImage: "gearshape") }
                    .tag(AppTab.settings)
            }
            .environmentObject(model)
            .environmentObject(model.profiles)
            .environmentObject(model.settings)
            .environmentObject(model.history)
            .environmentObject(model.queue)
            .environmentObject(model.rules)
            .environmentObject(model.tags)
            .environmentObject(model.scanner)
            .environmentObject(model.engine)
            .tint(Palette.blue)
            .preferredColorScheme(.dark)
            // Live language switch: Text lookups follow the locale, and .id() rebuilds the tree.
            .environment(\.locale, Locale(identifier: settings.languageCode))
            .id(settings.languageCode)
            .onOpenURL { model.open($0) }
            .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { model.continueActivity($0) }
        }
        .onChange(of: phase) { _, now in
            if now == .active {
                model.queue.kick()
                model.runPendingScan()
            }
            if now == .background, model.scanner.batchOn { model.scanner.setBatch(false) }
        }
    }
}
