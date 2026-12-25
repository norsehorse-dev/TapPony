#if DEBUG
import Foundation
import TapPonyKit

/// Demo data for App Store screenshots, used only in Debug builds launched with
/// `-seedDemo` (fastlane snapshot, see fastlane/Snapfile and UITests/SnapshotTests.swift).
/// It replaces profiles, rules, named tags and history with a small warehouse setup in
/// the screenshot's language, and puts a finished scan on the Scan tab. No network,
/// no NFC session. Example hosts use the reserved example.com/.net/.org domains.
enum DemoSeed {
    static let argument = "-seedDemo"
    static var isActive: Bool { ProcessInfo.processInfo.arguments.contains(argument) }

    /// `-demoScreen scan|profile|rules|tags|history` opens that screen straight away. The iPhone Duo
    /// captures (tools/duo-screenshots.sh) use it, since simctl can't tap through the app.
    private static var screen: String? {
        let args = ProcessInfo.processInfo.arguments
        guard isActive, let i = args.firstIndex(of: "-demoScreen"), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    /// Where the Profiles tab starts.
    static var initialPath: [String] {
        switch screen {
        case "profile": return ["DEMO-WAREHOUSE"]
        case "rules": return [ProfilesView.rulesRoute]
        default: return []
        }
    }

    private struct Texts {
        let warehouse, door, rounds, dock, shelf, frontDoor, checkpoint, dockRule, result, message: String
    }

    private static let texts: [String: Texts] = [
        "en": Texts(warehouse: "Warehouse check-in", door: "Front door log", rounds: "Security rounds",
                    dock: "Loading dock A", shelf: "Shelf 12", frontDoor: "Front door", checkpoint: "Checkpoint 4",
                    dockRule: "Dock and shelves", result: "Shelf 12 checked in", message: "4 of 9 shelves done"),
        "de": Texts(warehouse: "Lager-Check-in", door: "Haustür-Protokoll", rounds: "Kontrollgang",
                    dock: "Laderampe A", shelf: "Regal 12", frontDoor: "Haustür", checkpoint: "Kontrollpunkt 4",
                    dockRule: "Rampe und Regale", result: "Regal 12 eingecheckt", message: "4 von 9 Regalen erledigt"),
        "es": Texts(warehouse: "Registro de almacén", door: "Registro de la puerta", rounds: "Rondas de seguridad",
                    dock: "Muelle de carga A", shelf: "Estante 12", frontDoor: "Puerta principal", checkpoint: "Punto de control 4",
                    dockRule: "Muelle y estantes", result: "Estante 12 registrado", message: "4 de 9 estantes listos"),
        "fr": Texts(warehouse: "Pointage entrepôt", door: "Journal porte d’entrée", rounds: "Rondes de sécurité",
                    dock: "Quai de chargement A", shelf: "Étagère 12", frontDoor: "Porte d’entrée", checkpoint: "Point de contrôle 4",
                    dockRule: "Quai et étagères", result: "Étagère 12 pointée", message: "4 étagères sur 9 faites"),
        "pt-BR": Texts(warehouse: "Check-in do depósito", door: "Registro da porta", rounds: "Rondas de segurança",
                       dock: "Doca de carga A", shelf: "Prateleira 12", frontDoor: "Porta da frente", checkpoint: "Ponto de controle 4",
                       dockRule: "Doca e prateleiras", result: "Prateleira 12 registrada", message: "4 de 9 prateleiras feitas"),
        "ru": Texts(warehouse: "Отметка на складе", door: "Журнал входной двери", rounds: "Обход охраны",
                    dock: "Погрузочная рампа A", shelf: "Стеллаж 12", frontDoor: "Входная дверь", checkpoint: "Контрольная точка 4",
                    dockRule: "Рампа и стеллажи", result: "Стеллаж 12 отмечен", message: "Готово 4 из 9 стеллажей"),
        "zh-Hans": Texts(warehouse: "仓库签到", door: "前门记录", rounds: "安保巡查",
                         dock: "装卸区 A", shelf: "12 号货架", frontDoor: "前门", checkpoint: "4 号检查点",
                         dockRule: "装卸区和货架", result: "12 号货架已签到", message: "已完成 4/9 个货架"),
    ]

    @MainActor
    static func run(_ model: AppModel) {
        let t = texts[model.settings.languageCode] ?? texts["en"]!

        for p in model.profiles.profiles { model.profiles.delete(p.id) }
        model.history.clear()
        SecretStore.put("INVENTORY_TOKEN", "demo-token")

        var after = AfterSpec()
        after.messageField = "json:message"
        after.successText = "{message}"
        let warehouse = Profile(
            id: "DEMO-WAREHOUSE", name: t.warehouse,
            request: RequestSpec(
                method: "POST", url: "https://inventory.example.com/api/scan",
                body: BodySpec(type: .json, template: "{\n  \"tag\": \"{uid}\",\n  \"name\": \"{tag_label}\",\n  \"time\": \"{timestamp}\"\n}")),
            auth: .bearer(secret: "INVENTORY_TOKEN"), after: after)
        let door = Profile(
            id: "DEMO-DOOR", name: t.door,
            request: RequestSpec(method: "POST", url: "https://home.example.net/hooks/front-door",
                                 body: BodySpec(type: .json, template: "{\"uid\":\"{uid}\",\"at\":\"{timestamp}\"}")))
        let rounds = Profile(
            id: "DEMO-ROUNDS", name: t.rounds,
            request: RequestSpec(method: "GET", url: "https://rounds.example.org/checkpoint?tag={uid}", body: BodySpec(type: .none)))
        for p in [warehouse, door, rounds] { model.profiles.save(p) }
        model.settings.activeProfileId = warehouse.id

        model.tags.save(TagRegistry(tags: [
            TagEntry(uid: "04A27F1B5E8000", label: t.shelf, profile: warehouse.id),
            TagEntry(uid: "04A2113C6A2280", label: t.dock, profile: warehouse.id),
            TagEntry(uid: "04B91C2A7F6D80", label: t.frontDoor, profile: door.id),
            TagEntry(uid: "E004015012345678", label: t.checkpoint, profile: rounds.id),
        ]))
        model.rules.save(RuleSet(enabled: true, unmatched: RuleSet.unmatchedActive, rules: [
            Rule(id: "DEMO-RULE-1", name: t.dockRule, match: RuleMatch(field: "uid", op: "prefix", value: "04A2"), profiles: [warehouse.id]),
            Rule(id: "DEMO-RULE-2", name: t.frontDoor, match: RuleMatch(field: "tag_label", op: "equals", value: t.frontDoor), profiles: [door.id]),
        ]))

        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let minute: Int64 = 60_000
        let rows: [(Int64, Profile, String, Int?, Int?, String)] = [
            (190, rounds, "E004015012345678", 200, 142, ""),
            (150, door, "04B91C2A7F6D80", 200, 96, ""),
            (95, warehouse, "04A2113C6A2280", 503, 211, ""),
            (94, warehouse, "04A2113C6A2280", 200, 88, ""),
            (60, rounds, "E004015012345678", nil, nil, "The Internet connection appears to be offline."),
            (31, door, "04B91C2A7F6D80", 200, 73, ""),
            (12, warehouse, "04A2113C6A2280", 200, 91, ""),
            (1, warehouse, "04A27F1B5E8000", 200, 84, ""),
        ]
        for (ago, p, uid, status, latency, error) in rows {
            model.history.record(HistoryEntry(
                timeMs: now - ago * minute, profileId: p.id, profileName: p.name, uid: uid, chip: "", tagType: "",
                outcome: HistoryCsv.outcome(buildError: nil, status: status), status: status, latencyMs: latency,
                error: error, message: status == 200 && p.id == warehouse.id ? t.message : nil,
                request: "\(p.request.method) \(p.request.url)", requestBody: nil, responseBody: nil))
        }

        let body = "{\"message\":\"\(t.message)\"}"
        model.scanner.showDemo([ScanOutcome(
            scanTimeMs: now - minute, profileId: warehouse.id, profileName: warehouse.name,
            uid: "04A27F1B5E8000", chip: "", tagType: "", randomUid: false, request: nil,
            result: SendResult(status: 200, latencyMs: 84, responseBody: body),
            buildError: nil, message: t.message, resultText: t.result)])

        switch screen {
        case "profile", "rules": model.tab = .profiles
        case "tags": model.tab = .tags
        case "history": model.tab = .history
        default: break
        }
    }
}
#endif
