import AppKit
import BandoCore
import Foundation
import Observation
import UserNotifications

/// Estado do app. Relê o banco quando outro processo avisa (Darwin
/// notification), sem polling.
@MainActor
@Observable
final class AppModel {
    // Dados
    var config: BandoConfig?
    var projects: [Project] = []
    var sessions: [Session] = []
    var teams: [TeamRecord] = []
    var teamEdges: [TeamEdgeRecord] = []
    var teamEvents: [String: [SessionEvent]] = [:]
    var availability: [String: AgentAvailability] = [:]
    /// Estado de conexão de cada provider (`connected` / `localOffline` / `disconnected`).
    var providerStates: [String: ProviderConnectionState] = [:]
    /// Modelos descobertos ao vivo em servidores locais (Ollama, LM Studio, etc.).
    var discoveredModels: [String: [String]] = [:]
    /// Contexto e custo por sessão (só agentes que gravam uso, como o Claude Code).
    var contexts: [String: ContextSummary] = [:]
    /// Economia do compressor por sessão (só sessões com compressor).
    var compression: [String: CompressorSavings] = [:]
    var prices = PriceTable(models: [:])
    var loadError: String?

    // Seleção e layout
    /// Sessão aberta. Guardada para reabrir o app no mesmo lugar.
    var selection: String? {
        didSet { if let selection { Prefs.store.set(selection, forKey: "selection") } }
    }
    /// Sessão que estava aberta quando o app fechou; usada uma vez, ao carregar.
    @ObservationIgnored private var restoredSelection = Prefs.store.string(forKey: "selection")
    var sidebarMode: SidebarMode = .byProject
    var sidebarWidth: CGFloat = 250
    /// Esmaecer os painéis sem foco na grade. Guardado entre aberturas do app.
    var dimUnfocused = Prefs.store.object(forKey: "dimUnfocused") as? Bool ?? true {
        didSet { Prefs.store.set(dimUnfocused, forKey: "dimUnfocused") }
    }
    /// Grade ligada (senão mostra só a sessão selecionada).
    var gridMode = false
    var gridCols = 2
    var gridRows = 2
    /// Proporções das colunas e linhas (somam 1). Ajustadas arrastando as divisórias.
    var colFractions: [Double] = [0.5, 0.5]
    var rowFractions: [Double] = [0.5, 0.5]
    static let maxGrid = 4
    var gridCells: [String?] = []
    var focusedCell = 0
    var showInspector = false
    /// Painel de arquivos à direita da sessão. Guardado entre aberturas do app.
    var showFiles = Prefs.store.bool(forKey: "showFiles") {
        didSet { Prefs.store.set(showFiles, forKey: "showFiles") }
    }
    var filesWidth: CGFloat = Prefs.store.object(forKey: "filesWidth") as? CGFloat ?? 280 {
        didSet { Prefs.store.set(filesWidth, forKey: "filesWidth") }
    }
    /// Arquivo aberto em cada sessão (id da sessão → caminho absoluto).
    var openFiles: [String: String] = [:]
    /// Edições não salvas por arquivo (caminho absoluto). Ficam aqui, e não no
    /// visualizador, para sobreviver à troca de aba e de sessão.
    var drafts: [String: FileDraft] = [:]

    /// Troca ou fecha o arquivo da sessão; com edição não salva, pergunta antes.
    func setOpenFile(_ path: String?, for sessionId: String) {
        if let current = openFiles[sessionId], current != path, drafts[current] != nil {
            let alert = NSAlert()
            alert.messageText = "Descartar as mudanças em \((current as NSString).lastPathComponent)?"
            alert.informativeText = "Você editou este arquivo e não salvou."
            alert.addButton(withTitle: "Cancelar")
            alert.addButton(withTitle: "Descartar").hasDestructiveAction = true
            guard alert.runModal() == .alertSecondButtonReturn else { return }
            drafts[current] = nil
        }
        openFiles[sessionId] = path
    }
    var showSidebar = true
    var showNewSession = false
    var showPalette = false
    var showShortcuts = false
    /// Sessões a confirmar no modal de parar.
    var stopRequest: StopRequest?
    /// Sessões marcadas para ação em lote (Cmd+clique na lateral).
    var multiSelection: Set<String> = []
    /// Projetos marcados para tirar da lateral (Cmd+clique no cabeçalho).
    var projectSelection: Set<String> = []
    /// Modo de seleção ligado pelo botão "Selecionar" do rodapé.
    var selectMode = false
    var isSelecting: Bool { selectMode || !multiSelection.isEmpty || !projectSelection.isEmpty }
    func endSelection() { selectMode = false; multiSelection = []; projectSelection = [] }
    func toggleProjectMark(_ id: String) {
        if projectSelection.contains(id) { projectSelection.remove(id) } else { projectSelection.insert(id) }
    }
    /// Sessões a confirmar no modal de apagar (uma, pelo hover, ou o lote).
    var deleteRequest: DeleteRequest?
    var renaming: Session?
    /// Aviso curto no rodapé do painel (andamento de uma troca de agente etc.).
    var toast: String?
    /// Versão nova já baixada, esperando reiniciar (mostrada no rodapé da lateral).
    var updateReady: String?
    @ObservationIgnored private var updateObserver: NSObjectProtocol?
    var handoffDefault: HandoffMode {
        get { HandoffMode(rawValue: Prefs.store.string(forKey: "handoffDefault") ?? "") ?? .summary }
        set { Prefs.store.set(newValue.rawValue, forKey: "handoffDefault") }
    }
    var newSessionProject: String?

    // Aparência (guardada em UserDefaults pelo próprio app)
    var themePreference: String { didSet { save() } }
    var lightTheme: String { didSet { save() } }
    var darkTheme: String { didSet { save() } }
    var fontSize: Double { didSet { save() } }
    var systemIsDark = false

    @ObservationIgnored private(set) var service: SessionService?
    @ObservationIgnored private var observer: AnyObject?
    @ObservationIgnored private var appearanceObserver: NSKeyValueObservation?
    @ObservationIgnored private var appWakeObservers: [NSObjectProtocol] = []
    @ObservationIgnored private var liveActivityToken: NSObjectProtocol?
    @ObservationIgnored private var lastStatus: [String: SessionStatus] = [:]

    enum SidebarMode: String, CaseIterable { case byStatus, byProject, projects }

    /// O que o painel central mostra.
    enum Route: Equatable {
        /// Sessão selecionada (ou a grade).
        case sessions
        /// Página de um projeto.
        case project(String)
        /// Caixa de nova sessão (opcionalmente já num projeto).
        case composer(String?)
        /// Canvas multi-agente de uma equipe (nil = última ou primeira equipe).
        case canvas(String?)
    }
    var route: Route = .sessions {
        didSet { updateAppNapPolicy(for: sessions) }
    }
    var selectedTeamId: String? {
        didSet { if let selectedTeamId { Prefs.store.set(selectedTeamId, forKey: "selectedTeamId") } }
    }
    var canvasSelectedSessionId: String?
    var canvasCollapsedTerminals: Set<String> = []
    var canvasFocusEpoch = 0
    var showNewTeam = false
    var showAddProject = false
    var showImportWorkspace = false
    /// Agente usado por último na caixa de nova sessão.
    var lastAgent: String {
        get { Prefs.store.string(forKey: "lastAgent") ?? "claude" }
        set { Prefs.store.set(newValue, forKey: "lastAgent") }
    }

    func openComposer(project: String? = nil) {
        route = .composer(project ?? (route.projectId) ?? selectedSession?.projectId)
    }

    func openProject(_ id: String) { route = .project(id); sidebarMode = .projects }

    init() {
        let d = Prefs.store
        themePreference = d.string(forKey: "themePreference") ?? "system"
        lightTheme = d.string(forKey: "lightTheme") ?? BandoConfig.defaultLightTheme
        darkTheme = d.string(forKey: "darkTheme") ?? BandoConfig.defaultDarkTheme
        fontSize = d.object(forKey: "fontSize") as? Double ?? 13
        gridMode = d.bool(forKey: "gridMode")
        gridCols = min(max(d.integer(forKey: "gridCols").nonZero(or: 2), 1), Self.maxGrid)
        gridRows = min(max(d.integer(forKey: "gridRows").nonZero(or: 2), 1), Self.maxGrid)
        colFractions = Self.validFractions(d.array(forKey: "colFractions") as? [Double], count: gridCols)
        rowFractions = Self.validFractions(d.array(forKey: "rowFractions") as? [Double], count: gridRows)
        gridCells = (d.array(forKey: "gridCells") as? [String] ?? []).map { $0.isEmpty ? nil : $0 }
        selectedTeamId = d.string(forKey: "selectedTeamId")
    }

    private func save() {
        let d = Prefs.store
        d.set(themePreference, forKey: "themePreference")
        d.set(lightTheme, forKey: "lightTheme")
        d.set(darkTheme, forKey: "darkTheme")
        d.set(fontSize, forKey: "fontSize")
        d.set(gridMode, forKey: "gridMode")
        d.set(gridCols, forKey: "gridCols")
        d.set(gridRows, forKey: "gridRows")
        d.set(colFractions, forKey: "colFractions")
        d.set(rowFractions, forKey: "rowFractions")
        d.set(gridCells.map { $0 ?? "" }, forKey: "gridCells")
    }

    var palette: UIPalette { UIPalette(theme: theme) }

    var theme: ThemeDefinition? {
        config?.theme(preference: themePreference, systemIsDark: systemIsDark, light: lightTheme, dark: darkTheme)
    }

    // MARK: - Ciclo de vida

    func start() async {
        writePidFile()
        observer = ChangeNotifier.observe { [weak self] in
            Task { @MainActor in self?.refreshSessions() }
        }
        let handleWake: @Sendable (Notification) -> Void = { [weak self] _ in
            Task { @MainActor in self?.handleFocusOrWake() }
        }
        appWakeObservers = [
            NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main, using: handleWake),
            NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main, using: handleWake),
            NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main, using: handleWake),
        ]
        systemIsDark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        appearanceObserver = NSApp.observe(\.effectiveAppearance) { [weak self] app, _ in
            let dark = app.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            Task { @MainActor in self?.systemIsDark = dark }
        }
        await reload()
        // Só para testes e capturas: BANDO_OPEN=composer | projects | project:<nome>
        if let open = ProcessInfo.processInfo.environment["BANDO_OPEN"] {
            if open == "composer" { openComposer() }
            else if open == "projects" { sidebarMode = .projects }
            else if open.hasPrefix("update:") { updateReady = String(open.dropFirst(7)) }
            else if open.hasPrefix("session:") { gridMode = false; select(String(open.dropFirst(8))) }
            else if open.hasPrefix("project:"), let p = projects.first(where: { $0.name == String(open.dropFirst(8)) }) { openProject(p.id) }
        }
        updateObserver = NotificationCenter.default.addObserver(forName: Updater.updateReady, object: nil, queue: .main) { [weak self] n in
            let version = n.object as? String
            MainActor.assumeIsolated { self?.updateReady = version }
        }
        // Pedido de permissão não pode travar o carregamento: a resposta só
        // chega quando o usuário clica no aviso do sistema.
        if Bundle.main.bundleIdentifier != nil {
            Task.detached {
                _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
            }
        }
    }

    func stop() {
        for obs in appWakeObservers {
            NotificationCenter.default.removeObserver(obs)
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
        }
        appWakeObservers = []
        if let token = liveActivityToken {
            ProcessInfo.processInfo.endActivity(token)
            liveActivityToken = nil
        }
        try? FileManager.default.removeItem(at: BandoPaths.standard().stateDir.appendingPathComponent("app.pid"))
    }

    private func handleFocusOrWake() {
        canvasFocusEpoch &+= 1
        refreshSessions()
        // Voltou do Terminal onde mandou atualizar uma CLI: relê as versões. Segue
        // tentando a cada volta até ver mudança, por no máximo 15 minutos.
        if let since = cliChangePendingSince {
            if Date().timeIntervalSince(since) > 900 { cliChangePendingSince = nil } else { refreshAvailability(minimumAge: 3) }
        }
        guard let service, sessions.contains(where: \.status.isLive) else { return }
        Task.detached(priority: .utility) {
            try? service.reconcile()
            await MainActor.run { self.refreshSessions() }
        }
    }

    private func updateAppNapPolicy(for fresh: [Session]) {
        // Só com o Canvas aberto e um membro de equipe ativo: os agentes rodam no
        // tmux e a orquestração no bando mcp-bridge, fora do app. Desligar o App Nap
        // sempre que algo trabalha tiraria o agrupamento de timers do app inteiro.
        var canvasOpen = false
        if case .canvas = route { canvasOpen = true }
        let hasActiveWork = canvasOpen && fresh.contains {
            $0.teamId != nil && ($0.status == .working || $0.status == .starting || $0.status == .waiting)
        }
        if hasActiveWork, liveActivityToken == nil {
            liveActivityToken = ProcessInfo.processInfo.beginActivity(
                options: .userInitiatedAllowingIdleSystemSleep,
                reason: "Sessões de agentes ativas no Bando"
            )
        } else if !hasActiveWork, let token = liveActivityToken {
            ProcessInfo.processInfo.endActivity(token)
            liveActivityToken = nil
        }
    }

    private func writePidFile() {
        let paths = BandoPaths.standard()
        try? FileManager.default.createDirectory(at: paths.stateDir, withIntermediateDirectories: true)
        try? "\(ProcessInfo.processInfo.processIdentifier)".write(
            to: paths.stateDir.appendingPathComponent("app.pid"), atomically: true, encoding: .utf8)
    }

    /// Recarrega config e banco (config pode ter mudado no disco).
    func reload() async {
        do {
            let result = try await Task.detached(priority: .userInitiated) { () -> (SessionService, [String: AgentAvailability]) in
                let service = try SessionService()
                try? service.reconcile()
                var avail: [String: AgentAvailability] = [:]
                for a in service.config.sortedAgents { avail[a.id] = a.availability(probeVersion: false) }
                return (service, avail)
            }.value
            service = result.0
            config = result.0.config
            availability = result.1
            loadError = nil
            refreshSessions()
            refreshProviders()
            // Preços: catálogo + fonte remota (baixada no máximo 1× por dia).
            Task.detached(priority: .utility) {
                await PriceTable.refreshRemote()
                let table = PriceTable.load()
                await MainActor.run { self.prices = table; self.refreshContexts() }
            }
            // Versões de cada CLI em segundo plano (cada uma leva até ~1 s).
            let agents = result.0.config.sortedAgents
            lastAvailabilityProbe = Date()
            Task.detached(priority: .utility) {
                let value = Self.probeAvailability(agents)
                await MainActor.run { self.availability = value }
            }
        } catch {
            loadError = error.localizedDescription
        }
    }

    /// Caminho e versão de cada CLI, em paralelo (cada uma pode levar ~1 s).
    nonisolated static func probeAvailability(_ agents: [AgentDefinition]) -> [String: AgentAvailability] {
        let probed = LockedBox([String: AgentAvailability]())
        DispatchQueue.concurrentPerform(iterations: agents.count) { i in
            let a = agents[i].availability(probeVersion: true)
            probed.mutate { $0[a.agent.id] = a }
        }
        return probed.value
    }

    /// Relê o PATH do shell e a versão de cada CLI. A CLI pode ter sido instalada ou
    /// atualizada fora do app (no Terminal, por brew, npm ou pelo próprio agente), e sem
    /// isso o Bando seguiria mostrando e abrindo a cópia que achou na primeira leitura.
    /// `minimumAge` evita repetir a leitura quando ela acabou de acontecer.
    func refreshAvailability(minimumAge: TimeInterval = 0) {
        guard !refreshingAvailability, let agents = config?.sortedAgents else { return }
        if let last = lastAvailabilityProbe, Date().timeIntervalSince(last) < minimumAge { return }
        refreshingAvailability = true
        lastAvailabilityProbe = Date()
        Task.detached(priority: .utility) {
            ExecutableLocator.shared.refresh()
            let value = Self.probeAvailability(agents)
            await MainActor.run {
                let changed = value.mapValues { [$0.path, $0.version] } != self.availability.mapValues { [$0.path, $0.version] }
                self.availability = value
                self.refreshingAvailability = false
                // Mudou: o que o usuário rodou no Terminal já terminou.
                if changed { self.cliChangePendingSince = nil }
            }
        }
    }

    /// Chamado quando o app manda instalar ou atualizar uma CLI num Terminal à parte.
    /// Ao voltar para o Bando, as versões são relidas.
    func noteCliChangeStarted() { cliChangePendingSince = Date() }

    /// Releitura rápida das sessões e projetos (chamada a cada aviso).
    func refreshSessions() {
        guard let store = service?.store else { return }
        projects = (try? store.projects()) ?? []
        let fresh = (try? store.sessions()) ?? []
        teams = (try? store.teams()) ?? []
        teamEdges = (try? store.allTeamEdges()) ?? []
        if let tid = selectedTeamId, !teams.contains(where: { $0.id == tid }) { selectedTeamId = nil }
        if selectedTeamId == nil { selectedTeamId = teams.first?.id }
        let teamKinds = ["team-delegate", "team-handoff", "team-read", "team-return", "team-report"]
        var groupedEvents: [String: [SessionEvent]] = [:]
        for t in teams {
            let memberIds = fresh.filter { $0.teamId == t.id }.map(\.id)
            groupedEvents[t.id] = (try? store.events(forSessionIds: memberIds, kinds: teamKinds, limit: 40)) ?? []
        }
        teamEvents = groupedEvents
        updateAppNapPolicy(for: fresh)
        notifyTransitions(fresh)
        sessions = fresh
        multiSelection.formIntersection(fresh.map(\.id))
        if let sel = selection, !sessions.contains(where: { $0.id == sel }) { selection = nil }
        refreshContexts()
        refreshCompression()
        refreshTmux()
        // Grade ligada mas vazia (ex.: ao abrir o app): preenche com as ativas.
        if gridMode && gridSessions.isEmpty && sessions.contains(where: \.status.isLive) { autoFillGrid() }
        // Nunca deixa o centro vazio: abre a sessão mais urgente.
        // Ao abrir: volta para a sessão que estava aberta, se ainda existir.
        if selection == nil, let r = restoredSelection, sessions.contains(where: { $0.id == r }) { selection = r }
        if !sessions.isEmpty { restoredSelection = nil }
        if selection == nil, let first = orderedSessions.first ?? finishedSessions.first { selection = first.id }
        updateDockBadge()
    }

    /// Sessões que existem no tmux, por servidor. Lidas fora da main thread: a
    /// tela nunca roda o tmux enquanto desenha (rodar um processo e esperar
    /// dentro do desenho reentra no ciclo de atualização e derruba o app).
    var liveTmux: [String: Set<String>] = [:]
    @ObservationIgnored private var tmuxRefreshing = false
    @ObservationIgnored private var refreshingAvailability = false
    @ObservationIgnored private var lastAvailabilityProbe: Date?
    /// Quando o usuário mandou instalar/atualizar uma CLI e ainda não se viu mudança.
    @ObservationIgnored private var cliChangePendingSince: Date?

    /// Pede um título novo ao modelo (vale também para nome dado pelo usuário:
    /// pedir de novo é a forma de voltar ao nome automático).
    func regenerateTitle(_ id: String) {
        guard let service else { return }
        toast = "Gerando nome…"
        Task.detached(priority: .userInitiated) {
            _ = try? await service.store.pool.write { db in try db.execute(sql: "UPDATE session SET customName = 0 WHERE id = ?", arguments: [id]) }
            let title = try? service.refreshTitle(id, regenerate: true)
            await MainActor.run {
                self.toast = title.map { "Nome: \($0)" } ?? "Não deu para gerar um nome agora"
                self.refreshSessions()
            }
        }
    }

    /// Reinicia e instala a versão baixada (o Sparkle troca o app e reabre).
    func installUpdate() {
        NotificationCenter.default.post(name: Updater.showUpdate, object: nil)
    }

    func refreshTmux() {
        guard !tmuxRefreshing else { return }
        tmuxRefreshing = true
        let servers = Set(sessions.filter(\.status.isLive).map(\.tmuxServer)).union([Tmux.bandoServer])
        Task.detached(priority: .userInitiated) {
            var found: [String: Set<String>] = [:]
            for server in servers {
                if let tmux = try? Tmux(server: server) { found[server] = Set(tmux.listSessions()) }
            }
            await MainActor.run {
                if found != self.liveTmux { self.liveTmux = found }
                self.tmuxRefreshing = false
            }
        }
    }

    /// O terminal pode anexar? Enquanto a primeira leitura não chega, confia no
    /// estado gravado no banco.
    func canAttach(_ s: Session) -> Bool {
        guard s.status.isLive else { return false }
        guard let names = liveTmux[s.tmuxServer] else { return true }
        return names.contains(s.tmuxName)
    }

    /// Lê o contexto das sessões na tela (fora da main thread). O transcript
    /// só é relido quando a sessão muda, e cada leitura é de um arquivo só.
    @ObservationIgnored private var contextStamp: [String: Date] = [:]
    func refreshContexts() {
        var visible = Set([selection].compactMap { $0 } + (gridMode ? gridCells.prefix(cellCount).compactMap { $0 } : []))
        if case .canvas(let tid) = route, let activeTeam = tid ?? selectedTeamId {
            visible.formUnion(sessions.filter { $0.teamId == activeTeam }.map(\.id))
        }
        let targets = sessions.filter { visible.contains($0.id) && $0.nativeId != nil && contextStamp[$0.id] != $0.updatedAt }
        guard !targets.isEmpty else { return }
        for s in targets { contextStamp[s.id] = s.updatedAt }
        let prices = self.prices
        guard let store = service?.store else { return }
        Task.detached(priority: .utility) {
            var found: [String: ContextSummary] = [:]
            for s in targets { if let c = ContextSummary.quick(session: s, store: store, prices: prices) { found[s.id] = c } }
            let result = found
            await MainActor.run { self.contexts.merge(result) { _, n in n } }
        }
    }

    /// Leitores do JSONL do compressor, por sessão: cada um lembra até onde leu.
    @ObservationIgnored private var compressionReaders: [String: CompressorSavingsReader] = [:]

    /// Atualiza a economia do compressor das sessões na tela. Roda quando a
    /// lista de sessões muda (fim de turno, troca de estado), sem timer. Só
    /// lê as linhas novas do arquivo, poucos KB por turno.
    func refreshCompression() {
        guard let paths = service?.paths, let config else { return }
        var visible = Set([selection].compactMap { $0 } + (gridMode ? gridCells.prefix(cellCount).compactMap { $0 } : []))
        if case .canvas(let tid) = route, let activeTeam = tid ?? selectedTeamId {
            visible.formUnion(sessions.filter { $0.teamId == activeTeam }.map(\.id))
        }
        for s in sessions where visible.contains(s.id) {
            guard let id = s.compressor, let def = config.compressors[id] else { continue }
            if compressionReaders[s.id] == nil {
                compressionReaders[s.id] = CompressorSavingsReader(compressor: def, sessionId: s.id, paths: paths)
            }
            guard var reader = compressionReaders[s.id] else { continue }
            let totals = reader.update()
            compressionReaders[s.id] = reader
            if compression[s.id] != totals { compression[s.id] = totals }
        }
    }

    // MARK: - Consultas para a interface

    func session(_ id: String?) -> Session? { id.flatMap { id in sessions.first { $0.id == id } } }
    func project(_ id: String) -> Project? { projects.first { $0.id == id } }

    var selectedSession: Session? { session(selection) }

    /// Sessões agrupadas por urgência, como na lateral.
    var groups: [(title: String, sessions: [Session])] {
        let visible = sessions.filter { !$0.hidden }
        func pick(_ statuses: Set<SessionStatus>) -> [Session] {
            visible.filter { statuses.contains($0.status) && !$0.pinned }.sorted { $0.statusChangedAt > $1.statusChangedAt }
        }
        return [
            ("Fixadas", visible.filter(\.pinned).sorted { $0.status.urgency < $1.status.urgency }),
            ("Esperando você", pick([.waiting])),
            ("Com erro", pick([.error])),
            ("Pronto para revisar", pick([.review])),
            ("Trabalhando", pick([.working, .starting])),
            ("Na fila", pick([.queued])),
            ("Ociosas", pick([.idle])),
        ].filter { !$0.sessions.isEmpty }
    }

    var finishedSessions: [Session] {
        sessions.filter { ($0.status == .stopped || $0.status == .exited) && !$0.hidden && !$0.pinned }.sorted { $0.updatedAt > $1.updatedAt }
    }

    var counts: (waiting: Int, working: Int, review: Int) {
        (sessions.filter { $0.status == .waiting }.count,
         sessions.filter { $0.status == .working || $0.status == .starting }.count,
         sessions.filter { $0.status == .review }.count)
    }

    /// Ordem de navegação por teclado (⌘1…⌘9, ⌘J).
    var orderedSessions: [Session] { groups.flatMap(\.sessions) }

    // MARK: - Ações

    func select(_ id: String?) {
        selection = id
        if id != nil { route = .sessions }
        refreshContexts()
        guard let id, let s = session(id) else { return }
        if s.status == .review, let service {
            Task.detached { try? service.markSeen(id) }
        }
        if gridMode, let cell = gridSessions.firstIndex(where: { $0.id == id }) { focusedCell = cell }
    }

    func selectNextWaiting() {
        let waiting = sessions.filter { $0.status == .waiting || $0.status == .review }
            .sorted { $0.status.urgency < $1.status.urgency }
        guard !waiting.isEmpty else { return }
        let idx = waiting.firstIndex { $0.id == selection }.map { ($0 + 1) % waiting.count } ?? 0
        select(waiting[idx].id)
    }

    func selectIndex(_ i: Int) {
        let list = orderedSessions
        if i < list.count { select(list[i].id) }
    }

    func run(_ title: String, _ action: @escaping @Sendable (SessionService) throws -> Void) {
        guard let service else { return }
        Task.detached {
            do { try action(service) } catch {
                await MainActor.run { self.showError(title, error) }
            }
        }
    }

    /// Roda uma ação que cria sessão e já abre a nova.
    func runReturning(_ title: String, _ action: @escaping @Sendable (SessionService) throws -> Session) {
        guard let service else { return }
        Task.detached {
            do {
                let s = try action(service)
                await MainActor.run {
                    self.refreshSessions()
                    if self.gridMode { self.showInGrid(s.id) }
                    self.select(s.id)
                }
            } catch {
                await MainActor.run { self.showError(title, error) }
            }
        }
    }

    /// Troca de agente em segundo plano, mostrando o andamento no rodapé.
    func swapAgent(_ id: String, agent: String, provider: String?, model modelName: String?, handoff: HandoffMode) {
        guard let service else { return }
        toast = "Trocando de agente…"
        Task.detached {
            do {
                try service.swapAgent(id, agent: agent, provider: provider, model: modelName, handoff: handoff) { msg in
                    Task { @MainActor in self.toast = msg }
                }
                await MainActor.run {
                    self.toast = nil
                    self.refreshSessions()
                }
            } catch {
                await MainActor.run { self.toast = nil; self.showError("Trocar agente", error) }
            }
        }
    }

    func stopSession(_ id: String) { run("Parar") { _ = try $0.stop(id) } }

    /// Toda parada e todo apagar passam por um modal de confirmação.
    func requestStop(_ ids: [String]) { if !ids.isEmpty { stopRequest = StopRequest(sessionIds: ids) } }
    func requestDelete(_ ids: [String]) { if !ids.isEmpty { deleteRequest = DeleteRequest(sessionIds: ids) } }

    /// Para várias sessões de uma vez. Worktrees e branches ficam; cada uma pode ser retomada.
    func stopSessions(_ ids: [String]) {
        guard let service else { return }
        Task.detached {
            var failures: [Error] = []
            for id in ids {
                do { _ = try service.stop(id) } catch { failures.append(error) }
            }
            await MainActor.run {
                self.refreshSessions()
                if let first = failures.first { self.showError("Parar sessões", first) }
            }
        }
    }
    func resumeSession(_ id: String) { run("Retomar") { _ = try $0.resume(id) } }

    /// Tira projetos da lateral escondendo as sessões paradas deles. Nada é
    /// apagado; as sessões vão para "ocultas" e o projeto volta com sessão nova.
    func hideProjects(_ ids: Set<String>) {
        projectSelection.subtract(ids)
        let targets = sessions.filter { ids.contains($0.projectId) && !$0.hidden && !$0.status.isLive && $0.status != .queued }.map(\.id)
        guard let service, !targets.isEmpty else { return }
        Task.detached {
            for id in targets { try? service.setHidden(id, true) }
            await MainActor.run { self.refreshSessions() }
        }
    }

    func toggleMulti(_ id: String) {
        if multiSelection.contains(id) { multiSelection.remove(id) } else { multiSelection.insert(id) }
    }

    /// Apaga várias sessões e seus worktrees. Sem `force`, as que têm trabalho
    /// não salvo ficam (a trava continua valendo); devolve quantas ficaram.
    func deleteSessions(_ ids: [String], force: Set<String>) {
        guard let service else { return }
        multiSelection.subtract(ids)
        Task.detached {
            var failures: [Error] = []
            for id in ids {
                do {
                    try service.delete(id, options: .init(removeWorktree: true, deleteBranch: false, force: force.contains(id)))
                } catch BandoError.unsafeDelete {
                    continue
                } catch { failures.append(error) }
            }
            await MainActor.run {
                self.refreshSessions()
                if let first = failures.first { self.showError("Apagar sessões", first) }
            }
        }
    }

    func deleteSession(_ id: String, force: Bool = false) {
        guard let service else { return }
        Task.detached {
            do {
                try service.delete(id, options: .init(removeWorktree: true, deleteBranch: false, force: force))
            } catch BandoError.unsafeDelete(let why) {
                await MainActor.run { self.confirmForceDelete(id, why: why) }
            } catch {
                await MainActor.run { self.showError("Apagar", error) }
            }
        }
    }

    private func confirmForceDelete(_ id: String, why: String) {
        let alert = NSAlert()
        alert.messageText = "Apagar mesmo assim?"
        alert.informativeText = "\(why.prefix(1).uppercased() + why.dropFirst()). Esse trabalho será perdido."
        alert.addButton(withTitle: "Cancelar")
        alert.addButton(withTitle: "Apagar").hasDestructiveAction = true
        if alert.runModal() == .alertSecondButtonReturn { deleteSession(id, force: true) }
    }

    func showError(_ title: String, _ error: Error) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = error.localizedDescription
        alert.alertStyle = .warning
        alert.runModal()
    }

    func reveal(_ s: Session) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: s.worktreePath)])
    }

    // MARK: - Grade

    /// Limite de sessões na grade (colunas × linhas escolhidas, até 4×4).
    var cellCount: Int { gridCols * gridRows }
    /// Sessões que estão na grade, na ordem (só as que ainda existem).
    var gridSessions: [Session] { gridCells.compactMap { session($0) }.prefix(cellCount).map { $0 } }

    static func validFractions(_ f: [Double]?, count: Int) -> [Double] {
        guard count > 0 else { return [] }
        guard let f, f.count == count, f.allSatisfy({ $0 > 0.05 }) else { return Array(repeating: 1 / Double(count), count: count) }
        let total = f.reduce(0, +)
        return f.map { $0 / total }
    }

    /// Proporções para o formato exibido agora (zera quando o número muda).
    func fractions(columns: Bool, count: Int) -> [Double] {
        Self.validFractions(columns ? colFractions : rowFractions, count: count)
    }

    /// Define o limite da grade (até 4×4). 1×1 volta para uma sessão.
    func setGrid(cols: Int, rows: Int) {
        let c = min(max(cols, 1), Self.maxGrid), r = min(max(rows, 1), Self.maxGrid)
        if c == 1 && r == 1 { gridMode = false; save(); return }
        gridCols = c; gridRows = r
        gridMode = true
        compactGrid()
        if gridSessions.isEmpty { autoFillGrid() }
        focusedCell = min(focusedCell, max(gridSessions.count - 1, 0))
        save()
    }

    func setSingle() { gridMode = false; save() }

    /// Abre só uma sessão no painel. A grade fica guardada para voltar com ⌥⌘G.
    func openAlone(_ id: String) {
        setSingle()
        select(id)
    }

    func toggleGrid() {
        if gridMode { setSingle() } else { setGrid(cols: max(gridCols, 2), rows: max(gridRows, 1)) }
    }

    /// Remove da lista sessões que não existem mais e células vazias.
    func compactGrid() {
        gridCells = gridCells.compactMap { $0 }.filter { session($0) != nil }.map { Optional($0) }
    }

    func equalize(columns: Bool) {
        if columns { colFractions = [] } else { rowFractions = [] }
        save()
    }

    /// Move a divisória entre `index` e `index + 1` (fração do total).
    func resize(columns: Bool, at index: Int, count: Int, by delta: Double, persist: Bool) {
        var f = fractions(columns: columns, count: count)
        guard index + 1 < f.count else { return }
        let minimum = 0.12
        let d = max(min(delta, f[index + 1] - minimum), minimum - f[index])
        f[index] += d; f[index + 1] -= d
        if columns { colFractions = f } else { rowFractions = f }
        if persist { save() }
    }

    /// Preenche a grade com as sessões vivas, as que esperam você primeiro.
    func autoFillGrid() {
        let live = sessions.filter { $0.status.isLive && !$0.hidden }.sorted { $0.status.urgency < $1.status.urgency }
        gridCells = live.prefix(cellCount).map { Optional($0.id) }
        save()
    }

    func emptyGrid() {
        gridCells = []
        save()
    }

    var gridIsFull: Bool { gridSessions.count >= cellCount }

    /// Põe a sessão na posição `index`: troca de lugar se já estava na grade,
    /// substitui se a posição existe, senão acrescenta.
    func place(_ id: String, inCell index: Int) {
        compactGrid()
        var ids = gridCells.compactMap { $0 }
        if let from = ids.firstIndex(of: id) {
            if index < ids.count { ids.swapAt(from, index) }
        } else if index < ids.count {
            ids[index] = id
        } else if ids.count < cellCount {
            ids.append(id)
        }
        gridCells = ids.map { Optional($0) }
        focusedCell = ids.firstIndex(of: id) ?? 0
        save()
    }

    /// Soltar na grade: uma sessão, ou "project:<id>" para as sessões ativas
    /// do projeto. Entra na posição `slot` (as outras andam uma casa); com
    /// `replace`, troca a sessão daquela célula.
    @discardableResult
    func dropIntoGrid(_ payloads: [String], at slot: Int, replace: Bool) -> Bool {
        var ids: [String] = []
        for p in payloads {
            if p.hasPrefix("project:") {
                let pid = String(p.dropFirst("project:".count))
                ids += sessions.filter { $0.projectId == pid && $0.status.isLive }
                    .sorted { $0.status.urgency < $1.status.urgency }.map(\.id)
            } else if session(p) != nil {
                ids.append(p)
            }
        }
        guard let first = ids.first else { return false }
        if !gridMode { setGrid(cols: max(gridCols, 2), rows: max(gridRows, 1)) }
        compactGrid()
        if replace {
            place(first, inCell: slot)
            return true
        }
        var cells = gridCells.compactMap { $0 }
        // Grade cheia: cresce para o formato recomendado em vez de substituir.
        let needed = min(cells.count + ids.filter { !cells.contains($0) }.count, Self.maxGrid * Self.maxGrid)
        if needed > cellCount {
            let shape = SessionGrid.shape(needed, chosen: (0, 0), fit: Self.maxGrid)
            gridCols = shape.0; gridRows = shape.1
            colFractions = []; rowFractions = []
        }
        var at = min(slot, cells.count)
        for id in ids {
            if let from = cells.firstIndex(of: id) {
                cells.remove(at: from)
                if from < at { at -= 1 }
            }
            guard cells.count < cellCount else { break }
            cells.insert(id, at: min(at, cells.count))
            at += 1
        }
        gridCells = cells.map { Optional($0) }
        focusedCell = cells.firstIndex(of: first) ?? 0
        save()
        return true
    }

    func showInGrid(_ id: String) {
        if !gridMode { setGrid(cols: max(gridCols, 2), rows: max(gridRows, 1)) }
        compactGrid()
        if gridCells.contains(id) { focusedCell = gridCells.firstIndex(of: id) ?? 0; return }
        if gridIsFull {
            place(id, inCell: focusedCell)
        } else {
            gridCells.append(id)
            focusedCell = gridCells.count - 1
            save()
        }
    }

    func removeFromGrid(_ id: String) {
        gridCells.removeAll { $0 == id }
        focusedCell = min(focusedCell, max(gridCells.count - 1, 0))
        save()
    }

    func clearCell(_ cell: Int) {
        compactGrid()
        guard cell < gridCells.count else { return }
        gridCells.remove(at: cell)
        save()
    }

    // MARK: - Notificações

    /// Notifica só o que mudou e só quando você não está olhando a sessão.
    private func notifyTransitions(_ fresh: [Session]) {
        defer { lastStatus = Dictionary(uniqueKeysWithValues: fresh.map { ($0.id, $0.status) }) }
        guard !lastStatus.isEmpty, Bundle.main.bundleIdentifier != nil else { return }
        for s in fresh {
            guard let before = lastStatus[s.id], before != s.status else { continue }
            let looking = NSApp.isActive && (selection == s.id || (gridMode && gridCells.prefix(cellCount).contains(s.id)))
            guard !looking else { continue }
            let title: String
            switch s.status {
            case .waiting: title = "\(s.name) está esperando você"
            case .review: title = "\(s.name) terminou"
            case .error: title = "\(s.name) falhou"
            default: continue
            }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = s.statusDetail ?? s.agent
            content.sound = s.status == .waiting ? .default : nil
            content.userInfo = ["session": s.id]
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "\(s.id)-\(s.status.rawValue)", content: content, trigger: nil))
        }
    }

    private func updateDockBadge() {
        let n = counts.waiting
        NSApp.dockTile.badgeLabel = n > 0 ? "\(n)" : nil
    }
}

/// Atalhos de grade (o usuário também escolhe qualquer combinação até 4×4).
struct GridPreset: Identifiable, Hashable {
    let cols: Int, rows: Int
    var id: String { "\(cols)x\(rows)" }
    var label: String { cols == 1 && rows == 1 ? "Uma sessão" : "\(cols) × \(rows)" }
    static let all: [GridPreset] = [
        .init(cols: 1, rows: 1), .init(cols: 2, rows: 1), .init(cols: 1, rows: 2), .init(cols: 2, rows: 2),
        .init(cols: 3, rows: 2), .init(cols: 3, rows: 3), .init(cols: 4, rows: 4),
    ]
}

extension Int {
    func nonZero(or fallback: Int) -> Int { self == 0 ? fallback : self }
}

extension AppModel.Route {
    var projectId: String? {
        switch self {
        case .project(let id): id
        case .composer(let id): id
        case .sessions, .canvas: nil
        }
    }
}

// MARK: - Equipes e Canvas

extension AppModel {
    func openCanvas(teamId: String? = nil) {
        if let teamId { selectedTeamId = teamId }
        else if selectedTeamId == nil { selectedTeamId = teams.first?.id }
        route = .canvas(selectedTeamId)
        refreshContexts()
    }

    func toggleCanvas() {
        if case .canvas = route { route = .sessions } else { openCanvas() }
    }

    var activeTeam: TeamRecord? {
        if case .canvas(let id) = route, let id, let t = teams.first(where: { $0.id == id }) { return t }
        if let id = selectedTeamId, let t = teams.first(where: { $0.id == id }) { return t }
        return teams.first
    }

    func team(_ id: String?) -> TeamRecord? { id.flatMap { id in teams.first { $0.id == id } } }

    func teamSessions(_ teamId: String) -> [Session] {
        sessions.filter { $0.teamId == teamId }
            .sorted { ($0.isOrchestrator ? 0 : 1, $0.createdAt) < ($1.isOrchestrator ? 0 : 1, $1.createdAt) }
    }

    func edges(for teamId: String) -> [TeamEdgeRecord] {
        teamEdges.filter { $0.teamId == teamId }
    }

    func teamActivity(for teamId: String) -> [SessionEvent] {
        teamEvents[teamId] ?? []
    }

    /// Última comunicação em que a sessão participou, de qualquer lado (quem delegou ou quem recebeu).
    func latestTeamInteraction(for sessionId: String, in teamId: String) -> SessionEvent? {
        teamActivity(for: teamId).first { $0.sessionId == sessionId || $0.peerId == sessionId }
    }

    func createTeam(_ req: TeamService.CreateTeamRequest) {
        guard let service else { return }
        toast = "Criando equipe \(req.name)…"
        Task.detached {
            do {
                let res = try TeamService(service: service).createTeam(req)
                await MainActor.run {
                    self.toast = nil
                    self.refreshSessions()
                    self.selectedTeamId = res.team.id
                    self.canvasSelectedSessionId = res.sessions.first(where: \.isOrchestrator)?.id ?? res.sessions.first?.id
                    self.route = .canvas(res.team.id)
                }
            } catch {
                await MainActor.run { self.toast = nil; self.showError("Criar equipe", error) }
            }
        }
    }

    func addTeamMember(
        to teamId: String,
        roleTitle: String,
        agent: String,
        provider: String?,
        model modelName: String?,
        compressor: String?,
        responsibilities: String,
        prompt: String?,
        isOrchestrator: Bool,
        worktree: WorktreePolicy,
        shareWithSessionId: String?,
        connectFromSessionId: String?,
        edgeKind: TeamEdgeKind,
        startNow: Bool
    ) {
        guard let service else { return }
        Task.detached {
            do {
                let depId = (edgeKind == .sequence || edgeKind == .handoff) ? connectFromSessionId : nil
                let s = try TeamService(service: service).addMember(
                    to: teamId, roleTitle: roleTitle, agent: agent, provider: provider, model: modelName,
                    compressor: compressor, responsibilities: responsibilities, prompt: prompt,
                    isOrchestrator: isOrchestrator, worktree: worktree, shareWithSessionId: shareWithSessionId,
                    dependsOnSessionId: depId, connectFromSessionId: connectFromSessionId, edgeKind: edgeKind,
                    startNow: startNow
                )
                await MainActor.run {
                    self.refreshSessions()
                    self.canvasSelectedSessionId = s.id
                }
            } catch {
                await MainActor.run { self.showError("Adicionar agente", error) }
            }
        }
    }

    func attachSession(_ sessionId: String, to teamId: String, at point: CGPoint? = nil) {
        guard let service else { return }
        Task.detached {
            do {
                _ = try TeamService(service: service).attachExistingSession(
                    sessionId, to: teamId,
                    canvasX: point.map { Double($0.x) }, canvasY: point.map { Double($0.y) }
                )
                await MainActor.run {
                    self.refreshSessions()
                    self.canvasSelectedSessionId = sessionId
                }
            } catch {
                await MainActor.run { self.showError("Vincular sessão", error) }
            }
        }
    }

    func connectTeamNodes(teamId: String, from: String, to: String, kind: TeamEdgeKind) {
        guard let service else { return }
        Task.detached {
            do {
                _ = try TeamService(service: service).connect(teamId: teamId, from: from, to: to, kind: kind)
                await MainActor.run { self.refreshSessions() }
            } catch {
                await MainActor.run { self.showError("Conectar nós", error) }
            }
        }
    }

    func disconnectTeamEdge(_ edgeId: String) {
        guard let service else { return }
        Task.detached {
            do {
                try TeamService(service: service).disconnect(edgeId: edgeId)
                await MainActor.run { self.refreshSessions() }
            } catch {
                await MainActor.run { self.showError("Remover ligação", error) }
            }
        }
    }

    func moveCanvasNode(_ sessionId: String, x: Double, y: Double) {
        guard let service else { return }
        if let idx = sessions.firstIndex(where: { $0.id == sessionId }) {
            sessions[idx].canvasX = x
            sessions[idx].canvasY = y
        }
        Task.detached {
            try? TeamService(service: service).updatePosition(sessionId: sessionId, x: x, y: y)
        }
    }

    func previewCanvasFrame(_ sessionId: String, x: Double, y: Double, width: Double?, height: Double?) {
        guard let idx = sessions.firstIndex(where: { $0.id == sessionId }) else { return }
        sessions[idx].canvasX = x
        sessions[idx].canvasY = y
        sessions[idx].canvasWidth = width
        sessions[idx].canvasHeight = height
    }

    func commitCanvasFrame(_ sessionId: String, x: Double, y: Double, width: Double?, height: Double?) {
        previewCanvasFrame(sessionId, x: x, y: y, width: width, height: height)
        guard let service else { return }
        Task.detached {
            try? TeamService(service: service).updateFrame(sessionId: sessionId, x: x, y: y, width: width, height: height)
        }
    }

    func updateTeamRole(
        sessionId: String,
        roleTitle: String?,
        responsibilities: String?,
        isOrchestrator: Bool?,
        agent: String?,
        provider: String?,
        model modelName: String?,
        compressor: String?,
        clearProvider: Bool,
        clearModel: Bool,
        clearCompressor: Bool
    ) {
        guard let service else { return }
        Task.detached {
            do {
                try TeamService(service: service).updateRole(
                    sessionId: sessionId, roleTitle: roleTitle, responsibilities: responsibilities,
                    isOrchestrator: isOrchestrator, agent: agent, provider: provider, model: modelName,
                    compressor: compressor, clearProvider: clearProvider, clearModel: clearModel,
                    clearCompressor: clearCompressor
                )
                await MainActor.run { self.refreshSessions() }
            } catch {
                await MainActor.run { self.showError("Atualizar papel", error) }
            }
        }
    }

    func delegateToNode(teamId: String, targetSessionId: String, task: String) {
        guard let service else { return }
        Task.detached {
            do {
                _ = try TeamService(service: service).delegate(to: targetSessionId, inTeam: teamId, task: task)
                await MainActor.run { self.refreshSessions() }
            } catch {
                await MainActor.run { self.showError("Delegar tarefa", error) }
            }
        }
    }

    func startTeam(_ teamId: String) {
        guard let service else { return }
        Task.detached {
            do {
                try TeamService(service: service).startTeam(teamId)
                await MainActor.run { self.refreshSessions() }
            } catch {
                await MainActor.run { self.showError("Iniciar equipe", error) }
            }
        }
    }

    func stopTeam(_ teamId: String) {
        guard let service else { return }
        Task.detached {
            do {
                try TeamService(service: service).stopTeam(teamId)
                await MainActor.run { self.refreshSessions() }
            } catch {
                await MainActor.run { self.showError("Parar equipe", error) }
            }
        }
    }

    func deleteTeam(_ teamId: String, force: Bool = false) {
        guard let service else { return }
        Task.detached {
            do {
                try TeamService(service: service).deleteTeam(teamId, removeWorktrees: true, deleteBranches: false, force: force)
                await MainActor.run {
                    if self.selectedTeamId == teamId { self.selectedTeamId = nil }
                    self.refreshSessions()
                    if self.teams.isEmpty, case .canvas = self.route { self.route = .sessions }
                }
            } catch BandoError.unsafeDelete(let why) {
                await MainActor.run {
                    let alert = NSAlert()
                    alert.messageText = "Apagar equipe mesmo assim?"
                    alert.informativeText = "\(why). Esse trabalho não salvo será perdido."
                    alert.addButton(withTitle: "Cancelar")
                    alert.addButton(withTitle: "Apagar").hasDestructiveAction = true
                    if alert.runModal() == .alertSecondButtonReturn {
                        self.deleteTeam(teamId, force: true)
                    }
                }
            } catch {
                await MainActor.run { self.showError("Apagar equipe", error) }
            }
        }
    }

    func autoLayoutTeam(_ teamId: String) {
        let members = teamSessions(teamId)
        let edges = edges(for: teamId)
        guard !members.isEmpty else { return }

        var level: [String: Int] = Dictionary(uniqueKeysWithValues: members.map { ($0.id, $0.isOrchestrator ? 0 : 0) })
        for _ in 0..<members.count {
            for e in edges {
                let next = (level[e.fromSessionId] ?? 0) + 1
                if next > (level[e.toSessionId] ?? 0) { level[e.toSessionId] = next }
            }
        }
        let grouped = Dictionary(grouping: members) { level[$0.id] ?? 0 }
        var xCursor: Double = 80
        for col in grouped.keys.sorted() {
            let nodes = grouped[col] ?? []
            var yCursor: Double = 80
            var maxColWidth: Double = 390
            for s in nodes {
                let w = s.canvasWidth ?? 390
                let h = s.canvasHeight ?? 290
                moveCanvasNode(s.id, x: xCursor, y: yCursor)
                yCursor += h + 50
                if w > maxColWidth { maxColWidth = w }
            }
            xCursor += maxColWidth + 80
        }
    }

    // MARK: - Providers conectados e modelos

    func refreshProviders() {
        guard let config else { return }
        let list = config.sortedProviders
        Task.detached(priority: .userInitiated) {
            let store = KeychainStore()
            let env = ProcessInfo.processInfo.environment
            var initial: [String: ProviderConnectionState] = [:]
            for p in list {
                initial[p.id] = ProviderDiscovery.connectionState(for: p, store: store, environment: env)
            }
            let snap = initial
            await MainActor.run { self.providerStates = snap }

            let probed = await ProviderDiscovery.probeLocalServers(for: list)
            var updated: [String: ProviderConnectionState] = [:]
            for p in list {
                updated[p.id] = ProviderDiscovery.connectionState(
                    for: p, store: store, environment: env, reachableLocals: probed.reachable
                )
            }
            let finalStates = updated
            let finalModels = probed.models
            await MainActor.run {
                self.providerStates = finalStates
                self.discoveredModels = finalModels
            }
        }
    }

    func connectionState(for providerId: String) -> ProviderConnectionState {
        if providerId == "default" { return .connected }
        return providerStates[providerId] ?? .disconnected
    }

    /// Providers suportados pelo agente, ordenados com "Conta do agente" e conectados primeiro.
    func providerOptions(for agentId: String) -> [(provider: ProviderDefinition, state: ProviderConnectionState)] {
        let supported = config?.providers(for: agentId) ?? []
        return supported
            .map { ($0, connectionState(for: $0.id)) }
            .sorted { a, b in
                func rank(_ item: (provider: ProviderDefinition, state: ProviderConnectionState)) -> Int {
                    if item.provider.id == "default" { return 0 }
                    switch item.state {
                    case .connected: return 1
                    case .localOffline: return 2
                    case .disconnected: return 3
                    }
                }
                let ra = rank(a), rb = rank(b)
                if ra != rb { return ra < rb }
                return a.provider.name.localizedCaseInsensitiveCompare(b.provider.name) == .orderedAscending
            }
    }

    /// Lista de modelos disponíveis para `(agente, provider)`.
    func modelOptions(for agentId: String, providerId: String) -> [String] {
        guard let config else { return [] }
        return ProviderDiscovery.models(for: agentId, providerId: providerId, config: config, discovered: discoveredModels)
    }

    /// Todos os providers conectados (além de "Conta do agente") com sua lista de modelos.
    var connectedProvidersWithModels: [(provider: ProviderDefinition, models: [String])] {
        guard let config else { return [] }
        return config.sortedProviders.compactMap { p in
            guard p.id != "default", connectionState(for: p.id) == .connected else { return nil }
            let list = ProviderDiscovery.models(for: "", providerId: p.id, config: config, discovered: discoveredModels)
            return (p, list)
        }
    }
}

struct StopRequest: Identifiable {
    let id = UUID()
    let sessionIds: [String]
}

struct DeleteRequest: Identifiable {
    let id = UUID()
    let sessionIds: [String]
}


/// Preferências do app. Cópias de teste (abertas com BANDO_STATE_DIR) usam um
/// domínio separado, para não mexer nas preferências do Bando de uso diário.
enum Prefs {
    // UserDefaults é seguro entre threads (documentação da Apple).
    nonisolated(unsafe) static let store: UserDefaults = {
        if ProcessInfo.processInfo.environment["BANDO_STATE_DIR"] != nil,
           let test = UserDefaults(suiteName: "io.github.nerigleston.bando.teste") { return test }
        return .standard
    }()
}

/// Texto editado e ainda não salvo de um arquivo, com a versão do disco em que
/// a edição começou (para saber se o agente mudou o arquivo no meio).
struct FileDraft: Equatable {
    var saved: String
    var text: String
}
