@testable import BandoCore
import Foundation
import GRDB
import Testing

@Suite("Ligações ortogonais do Canvas")
struct OrthogonalRouteTests {
    typealias R = OrthogonalRouter

    func rect(_ x: Double, _ y: Double, _ w: Double = 390, _ h: Double = 290) -> RouteRect {
        RouteRect(x: x, y: y, width: w, height: h)
    }

    func ports(_ a: RouteRect, _ b: RouteRect) -> (RoutePoint, RoutePoint) {
        (RoutePoint(x: a.maxX, y: a.midY), RoutePoint(x: b.minX, y: b.midY))
    }

    /// Todo trecho é horizontal ou vertical.
    func isOrthogonal(_ path: [RoutePoint]) -> Bool {
        zip(path, path.dropFirst()).allSatisfy { a, b in abs(a.x - b.x) < 0.001 || abs(a.y - b.y) < 0.001 }
    }

    /// Algum trecho entra no miolo do retângulo (a borda não conta).
    func crosses(_ path: [RoutePoint], _ r: RouteRect) -> Bool {
        for (a, b) in zip(path, path.dropFirst()) {
            let lowX = min(a.x, b.x), highX = max(a.x, b.x), lowY = min(a.y, b.y), highY = max(a.y, b.y)
            if highX > r.minX + 0.5, lowX < r.maxX - 0.5, highY > r.minY + 0.5, lowY < r.maxY - 0.5 { return true }
        }
        return false
    }

    @Test("destino à direita vira escada de três trechos, só com ângulos retos")
    func forwardStaircase() {
        let a = rect(80, 80), b = rect(550, 300)
        let (s, e) = ports(a, b)
        let path = R.route(from: s, to: e, source: a, target: b)
        #expect(path.count == 4)
        #expect(path.first == s)
        #expect(path.last == e)
        #expect(isOrthogonal(path))
        #expect(!crosses(path, a) && !crosses(path, b))
    }

    @Test("mesma altura vira linha reta")
    func sameHeightIsStraight() {
        let a = rect(80, 80), b = rect(550, 80)
        let (s, e) = ports(a, b)
        #expect(R.route(from: s, to: e, source: a, target: b) == [s, e])
    }

    @Test("destino atrás da origem contorna os nós sem atravessá-los")
    func backwardDetour() {
        let a = rect(600, 80), b = rect(100, 90)
        let (s, e) = ports(a, b)
        let path = R.route(from: s, to: e, source: a, target: b)
        #expect(path.first == s)
        #expect(path.last == e)
        #expect(isOrthogonal(path))
        #expect(!crosses(path, a) && !crosses(path, b))
        // Sai para a direita da origem e entra pela esquerda do destino.
        #expect(path[1].x > s.x)
        #expect(path[path.count - 2].x < e.x)
    }

    @Test("destino atrás e bem abaixo passa pelo vão entre os nós")
    func backwardThroughGap() {
        let a = rect(600, 40), b = rect(100, 500)
        let (s, e) = ports(a, b)
        let path = R.route(from: s, to: e, source: a, target: b)
        #expect(isOrthogonal(path))
        #expect(!crosses(path, a) && !crosses(path, b))
        let laneY = path.map(\.y).filter { $0 > a.maxY && $0 < b.minY }
        #expect(!laneY.isEmpty, "a faixa horizontal fica entre os dois nós")
    }

    @Test("rótulo cai sobre o caminho e comprimento soma os trechos")
    func labelAndLength() {
        let a = rect(80, 80), b = rect(550, 400)
        let (s, e) = ports(a, b)
        let path = R.route(from: s, to: e, source: a, target: b)
        let anchor = R.labelAnchor(of: path)
        let onPath = zip(path, path.dropFirst()).contains { p, q in
            anchor.x >= min(p.x, q.x) - 0.001 && anchor.x <= max(p.x, q.x) + 0.001
                && anchor.y >= min(p.y, q.y) - 0.001 && anchor.y <= max(p.y, q.y) + 0.001
        }
        #expect(onPath)
        let total = R.length(of: path)
        #expect(abs(total - ((e.x - s.x) + abs(e.y - s.y))) < 0.001)
        #expect(R.point(on: path, atDistance: 0) == s)
        #expect(R.point(on: path, atDistance: total + 50) == e)
        let half = R.point(on: path, atDistance: total / 2)
        #expect(abs(half.x - anchor.x) < 0.001 && abs(half.y - anchor.y) < 0.001)
    }

    @Test("a linha desvia de um nó que estaria no caminho")
    func avoidsObstacles() {
        // Origem e destino na mesma altura, com um terceiro nó exatamente entre eles.
        let a = rect(60, 100), b = rect(1100, 100)
        let blocker = rect(560, 80)
        let (s, e) = ports(a, b)
        let straight = R.route(from: s, to: e, source: a, target: b)
        #expect(crosses(straight, blocker), "sem obstáculo a linha seguiria reta")
        let path = R.route(from: s, to: e, source: a, target: b, obstacles: [blocker])
        #expect(isOrthogonal(path))
        #expect(!crosses(path, blocker) && !crosses(path, a) && !crosses(path, b))
        #expect(path.first == s && path.last == e)
    }

    @Test("a volta por fora mantém folga dos nós do meio")
    func detourKeepsClearance() {
        let orch = rect(60, 60), front = rect(600, 40), review = rect(1140, 230)
        let (s, e) = ports(review, orch)
        let path = R.route(from: s, to: e, source: review, target: orch, obstacles: [front])
        let padded = RouteRect(x: front.x - 14, y: front.y - 14, width: front.width + 28, height: front.height + 28)
        #expect(!crosses(path, padded))
        #expect(isOrthogonal(path))
    }

    @Test("rótulos de ligações que coincidem não ficam um sobre o outro")
    func labelsDoNotOverlap() {
        let a = rect(80, 80), b = rect(550, 400)
        let (s, e) = ports(a, b)
        let path = R.route(from: s, to: e, source: a, target: b)
        let anchors = R.labelAnchors(for: [path, path, path])
        #expect(anchors.count == 3)
        for i in 0..<anchors.count {
            for j in (i + 1)..<anchors.count {
                let apart = abs(anchors[i].x - anchors[j].x) >= 84 || abs(anchors[i].y - anchors[j].y) >= 20
                #expect(apart, "rótulos \(i) e \(j) se sobrepõem")
            }
        }
    }

    @Test("ligações paralelas entre o mesmo par ganham faixas diferentes")
    func parallelLanes() {
        let a = rect(80, 80), b = rect(550, 400)
        let (s, e) = ports(a, b)
        let first = R.route(from: s, to: e, source: a, target: b, lane: R.laneOffset(index: 0, count: 2))
        let second = R.route(from: s, to: e, source: a, target: b, lane: R.laneOffset(index: 1, count: 2))
        #expect(first[1].x != second[1].x)
        #expect(R.laneOffset(index: 0, count: 1) == 0)
    }
}

@Suite("Retorno automático entre agentes")
struct TeamReportTests {
    static let hasTmux = ExecutableLocator.shared.locate("tmux") != nil

    let root: URL
    let service: SessionService
    let store: BandoStore
    let teamService: TeamService

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("bando-report-tests-\(UUID().uuidString.prefix(8))")
        let paths = BandoPaths(configDir: root.appendingPathComponent("cfg"), stateDir: root.appendingPathComponent("state"))
        try FileManager.default.createDirectory(at: paths.configDir, withIntermediateDirectories: true)
        store = try BandoStore(paths: paths)
        service = SessionService(store: store, config: try BandoConfig.load(paths: paths))
        teamService = TeamService(service: service)
    }

    @Test("limpa a moldura do terminal e guarda só o final")
    func cleanTail() {
        let screen = """
        ╭──────────────────────╮
        │                      │
        ╰──────────────────────╯

        Implementei o endpoint.
        ────────────────────────
        Testes: 12 passaram
        """
        let tail = TeamContext.cleanTail(screen)
        #expect(tail == "Implementei o endpoint.\nTestes: 12 passaram")

        let many = (1...100).map { "linha \($0)" }.joined(separator: "\n")
        let limited = TeamContext.cleanTail(many, maxLines: 5)
        #expect(limited == "linha 96\nlinha 97\nlinha 98\nlinha 99\nlinha 100")
        #expect(TeamContext.cleanTail(String(repeating: "a", count: 5000), maxChars: 100).count <= 101)
    }

    @Test("mensagem de retorno traz papel, estado e resumo ou fim do terminal")
    func reportMessage() {
        let text = TeamContext.reportMessage([
            (role: "Revisor", shortId: "ab12cd34", status: "ocioso", summary: "Aprovado com 2 ressalvas.", tail: ""),
            (role: "Testes", shortId: "ef56ab78", status: "pronto para revisar", summary: nil, tail: "12 passaram"),
        ])
        #expect(text.hasPrefix(TeamContext.retornoPrefix))
        #expect(text.contains("Revisor"))
        #expect(text.contains("Aprovado com 2 ressalvas."))
        #expect(text.contains("Fim do terminal:\n12 passaram"))
    }

    /// Equipe com orquestrador e especialista, cada um num `cat` do tmux (que faz eco do que for colado).
    func makeTeam(server: String, leadStatus: SessionStatus = .idle) throws -> (lead: Session, worker: Session, team: TeamRecord, tmux: Tmux) {
        let dir = root.appendingPathComponent("projeto")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let project = try service.ensureProject(at: dir.path)
        let created = try teamService.createTeam(.init(
            project: project, name: "Retorno", goal: "Testar retorno",
            roles: [
                .init(roleId: "lead", name: "Orquestrador", agent: "claude", isOrchestrator: true, autoStart: false),
                .init(roleId: "worker", name: "Especialista", agent: "codex", autoStart: false),
            ],
            startNow: false
        ))
        let tmux = try Tmux(server: server)
        for s in created.sessions {
            try tmux.newSession(name: s.tmuxName, cwd: dir.path, command: ["/bin/cat"])
            let status: SessionStatus = s.isOrchestrator ? leadStatus : .idle
            try store.pool.write { db in
                try db.execute(sql: "UPDATE session SET tmuxServer = ?, status = ? WHERE id = ?", arguments: [server, status.rawValue, s.id])
            }
        }
        let lead = try #require(try store.session(created.sessions.first { $0.isOrchestrator }!.id))
        let worker = try #require(try store.session(created.sessions.first { !$0.isOrchestrator }!.id))
        return (lead, worker, created.team, tmux)
    }

    func screen(_ s: Session, _ tmux: Tmux) -> String { tmux.capture(s.tmuxName, lines: 80) }

    @Test("delegar liga os nós, espera o retorno e o entrega ao fim da vez", .enabled(if: TeamReportTests.hasTmux))
    func delegateThenReturn() throws {
        let (lead, worker, team, tmux) = try makeTeam(server: "bando-teste-\(UUID().uuidString.prefix(8))")
        defer { _ = try? tmux.tmux(["kill-server"]) }

        try teamService.delegate(to: "worker", inTeam: team.id, task: "Escrever o endpoint de login", fromSessionId: lead.id)

        // Sem ligação prévia, a delegação cria uma e marca o sentido da conversa.
        let edges = try store.edges(inTeam: team.id)
        #expect(edges.count == 1)
        #expect(edges.first?.kind == .delegate)
        #expect(edges.first?.lastDirection == .forward)
        // Um único evento no feed por delegação.
        let delegations = try store.events(forSessionIds: [worker.id], kinds: ["team-delegate"], limit: 10)
        #expect(delegations.count == 1)
        #expect(try store.session(worker.id)?.reportTo == lead.id)
        #expect(try store.session(worker.id)?.status == .working)
        #expect(screen(worker, tmux).contains("Escrever o endpoint de login"))

        // O especialista termina a vez: o resultado chega ao terminal do orquestrador.
        try service.transition(worker.id, to: .idle, kind: "hook")
        let leadScreen = screen(lead, tmux)
        #expect(leadScreen.contains(TeamContext.retornoPrefix))
        #expect(leadScreen.contains("Especialista"))
        #expect(try store.session(worker.id)?.reportTo == nil)
        // Ida e volta em menos de 4 s aparecem como troca nos dois sentidos.
        #expect(try store.edges(inTeam: team.id).first?.lastDirection == .bidirectional)

        // Não entrega duas vezes (o `cat` mostra cada linha colada duas vezes: eco do tty e saída).
        func count() -> Int { screen(lead, tmux).components(separatedBy: TeamContext.retornoPrefix).count - 1 }
        let afterFirst = count()
        #expect(afterFirst > 0)
        teamService.deliverReportIfDue(memberId: worker.id)
        teamService.flushPendingReports(for: lead.id)
        #expect(count() == afterFirst)
    }

    @Test("delegante ocupado recebe o retorno só quando volta ao prompt", .enabled(if: TeamReportTests.hasTmux))
    func deferredWhileBusy() throws {
        let (lead, worker, team, tmux) = try makeTeam(server: "bando-teste-\(UUID().uuidString.prefix(8))", leadStatus: .working)
        defer { _ = try? tmux.tmux(["kill-server"]) }

        try teamService.delegate(to: "worker", inTeam: team.id, task: "Revisar o módulo", fromSessionId: lead.id)
        try service.transition(worker.id, to: .idle, kind: "hook")
        #expect(!screen(lead, tmux).contains(TeamContext.retornoPrefix))
        #expect(try store.session(worker.id)?.reportTo == lead.id)

        try service.transition(lead.id, to: .idle, kind: "hook")
        #expect(screen(lead, tmux).contains(TeamContext.retornoPrefix))
        #expect(try store.session(worker.id)?.reportTo == nil)
    }

    @Test("o resumo enviado por `bando team report` substitui o fim do terminal", .enabled(if: TeamReportTests.hasTmux))
    func explicitSummary() throws {
        let (lead, worker, team, tmux) = try makeTeam(server: "bando-teste-\(UUID().uuidString.prefix(8))")
        defer { _ = try? tmux.tmux(["kill-server"]) }

        try teamService.delegate(to: "worker", inTeam: team.id, task: "Corrigir o bug 42", fromSessionId: lead.id)
        try teamService.report(fromSessionId: worker.id, summary: "Bug 42 corrigido em auth.swift; testes verdes.")
        // Ainda trabalhando: nada entregue.
        #expect(!screen(lead, tmux).contains(TeamContext.retornoPrefix))
        try service.transition(worker.id, to: .review, kind: "hook")
        let text = screen(lead, tmux)
        #expect(text.contains("Bug 42 corrigido em auth.swift"))
        #expect(!text.contains("Fim do terminal"))
    }

    @Test("sair de iniciando para ocioso ou marcar como visto não conta como retorno")
    func noFalseReturns() throws {
        let dir = root.appendingPathComponent("projeto-falso")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let project = try service.ensureProject(at: dir.path)
        let created = try teamService.createTeam(.init(
            project: project, name: "Sem falsos",
            roles: [
                .init(roleId: "lead", name: "Líder", agent: "claude", isOrchestrator: true, autoStart: false),
                .init(roleId: "worker", name: "Worker", agent: "codex", autoStart: false),
            ],
            edges: [.init(fromRoleId: "lead", toRoleId: "worker", kind: .delegate)],
            startNow: false
        ))
        let worker = try #require(created.sessions.first { $0.roleId == "worker" })
        try store.pool.write { db in
            try db.execute(sql: "UPDATE session SET status = ? WHERE id = ?", arguments: [SessionStatus.starting.rawValue, worker.id])
        }

        try service.transition(worker.id, to: .idle, kind: "agent-start")
        try service.transition(worker.id, to: .review, kind: "hook")
        try service.transition(worker.id, to: .idle, kind: "seen")
        #expect(try store.edges(inTeam: created.team.id).first?.interactionCount == 0)
        #expect(try store.events(forSessionIds: [worker.id], kinds: ["team-return"], limit: 10).isEmpty)

        // Depois de trabalhar de verdade, o retorno aparece uma vez.
        try service.transition(worker.id, to: .working, kind: "hook")
        try service.transition(worker.id, to: .idle, kind: "hook")
        #expect(try store.edges(inTeam: created.team.id).first?.interactionCount == 1)
    }

    @Test("ponte MCP: tasks entrega a vários membros de uma vez; o resumo do membro chega ao orquestrador", .enabled(if: TeamReportTests.hasTmux))
    func mcpBatchDelegateAndReport() throws {
        let server = "bando-teste-\(UUID().uuidString.prefix(8))"
        let dir = root.appendingPathComponent("projeto-mcp")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let project = try service.ensureProject(at: dir.path)
        let created = try teamService.createTeam(.init(
            project: project, name: "MCP lote",
            roles: [
                .init(roleId: "lead", name: "Líder", agent: "claude", isOrchestrator: true, autoStart: false),
                .init(roleId: "a", name: "Ana", agent: "codex", autoStart: false),
                .init(roleId: "b", name: "Beto", agent: "codex", autoStart: false),
            ],
            startNow: false
        ))
        let tmux = try Tmux(server: server)
        defer { _ = try? tmux.tmux(["kill-server"]) }
        for s in created.sessions {
            try tmux.newSession(name: s.tmuxName, cwd: dir.path, command: ["/bin/cat"])
            try store.pool.write { db in
                try db.execute(sql: "UPDATE session SET tmuxServer = ?, status = ? WHERE id = ?",
                               arguments: [server, SessionStatus.idle.rawValue, s.id])
            }
        }
        let lead = try #require(created.sessions.first { $0.roleId == "lead" })
        let ana = try #require(created.sessions.first { $0.roleId == "a" })
        let beto = try #require(created.sessions.first { $0.roleId == "b" })
        let bridge = TeamMcpBridge(teamId: created.team.id, sessionId: lead.id, service: service)

        func call(_ name: String, _ args: [String: Any], as bridge: TeamMcpBridge) throws -> (text: String, isError: Bool) {
            let req = try JSONSerialization.data(withJSONObject: [
                "jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": ["name": name, "arguments": args],
            ])
            let result = try #require(bridge.handleMessage(req)?["result"] as? [String: Any])
            let text = ((result["content"] as? [[String: Any]])?.first?["text"] as? String) ?? ""
            return (text, (result["isError"] as? Bool) ?? false)
        }

        let started = Date()
        let batch = try call("team_delegate", ["tasks": [
            ["member": "a", "task": "Tarefa da Ana"],
            ["member": "b", "task": "Tarefa do Beto"],
        ]], as: bridge)
        let elapsed = Date().timeIntervalSince(started)
        #expect(!batch.isError)
        #expect(batch.text.contains("\"delivered\" : true"))
        #expect(batch.text.contains("retorno da equipe"))
        #expect(tmux.capture(ana.tmuxName, lines: 40).contains("Tarefa da Ana"))
        #expect(tmux.capture(beto.tmuxName, lines: 40).contains("Tarefa do Beto"))
        // Em paralelo: duas entregas não levam o dobro de uma.
        #expect(elapsed < 3.0, "entregas em paralelo levaram \(elapsed) s")
        #expect(try store.session(ana.id)?.reportTo == lead.id)
        #expect(try store.session(beto.id)?.reportTo == lead.id)

        // Um membro inexistente falha sozinho; os demais seguem.
        let partial = try call("team_delegate", ["tasks": [
            ["member": "a", "task": "Segunda para Ana"],
            ["member": "nao-existe", "task": "x"],
        ]], as: bridge)
        #expect(!partial.isError)
        #expect(partial.text.contains("\"delivered\" : false"))

        // O membro não recebe a ponte (só o orquestrador recebe); ele devolve o resumo exato
        // pelo comando `bando team report`, que chama `TeamService.report`. O resumo chega ao
        // orquestrador quando a vez do membro termina.
        _ = try teamService.report(fromSessionId: ana.id, summary: "Ana terminou: 3 arquivos.")
        try service.transition(ana.id, to: .idle, kind: "hook")
        #expect(tmux.capture(lead.tmuxName, lines: 80).contains("Ana terminou: 3 arquivos."))

        // Se a ponte for chamada à mão por um membro, ela recusa: só o orquestrador a usa.
        let anaBridge = TeamMcpBridge(teamId: created.team.id, sessionId: ana.id, service: service)
        #expect(try call("team_delegate", ["member": "b", "task": "x"], as: anaBridge).isError)

        // Sem delegação nem ligação para o orquestrador, o próprio líder não tem a quem reportar.
        #expect(throws: BandoError.self) {
            try teamService.report(fromSessionId: lead.id, summary: "oi")
        }
    }

    @Test("agente não delega a quem espera permissão do usuário")
    func refusesWaitingTarget() throws {
        guard Self.hasTmux else { return }
        let (lead, worker, team, tmux) = try makeTeam(server: "bando-teste-\(UUID().uuidString.prefix(8))")
        defer { _ = try? tmux.tmux(["kill-server"]) }
        try store.pool.write { db in
            try db.execute(sql: "UPDATE session SET status = ? WHERE id = ?", arguments: [SessionStatus.waiting.rawValue, worker.id])
        }
        #expect(throws: BandoError.self) {
            try teamService.delegate(to: "worker", inTeam: team.id, task: "qualquer coisa", fromSessionId: lead.id)
        }
        #expect(try store.session(worker.id)?.reportTo == nil)
    }
}
