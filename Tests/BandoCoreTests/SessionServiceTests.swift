@testable import BandoCore
import Foundation
import GRDB
import Testing

/// Serviço de sessões contra um banco e pastas temporárias (sem iniciar agente:
/// `startNow: false`, então não precisa de tmux).
@Suite("Serviço de sessões")
struct SessionServiceTests {
    let root: URL
    let paths: BandoPaths
    let service: SessionService

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("bando-tests-\(UUID().uuidString.prefix(8))")
        paths = BandoPaths(configDir: root.appendingPathComponent("cfg"), stateDir: root.appendingPathComponent("state"))
        try FileManager.default.createDirectory(at: paths.configDir, withIntermediateDirectories: true)
        let store = try BandoStore(paths: paths)
        service = SessionService(store: store, config: try BandoConfig.load(paths: paths))
    }

    func folder(_ name: String) throws -> URL {
        let url = root.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func git(_ args: [String], in dir: URL) throws {
        let r = try Shell.run(try Git().executable, args, cwd: dir.path)
        #expect(r.ok, "git \(args.joined(separator: " ")): \(r.stderr)")
    }

    @Test("pasta sem git: a sessão roda direto nela, sem worktree")
    func nonGitFolderRunsInPlace() throws {
        let dir = try folder("solta")
        let project = try service.ensureProject(at: dir.path)
        let s = try service.create(.init(project: project, prompt: "olhar", agent: "shell", useWorktree: true, startNow: false))
        #expect(s.usesWorktree == false)
        #expect(s.worktreePath == project.path)
        #expect(s.branch == nil)
    }

    @Test("sem modelo escolhido, vale o primeiro modelo do provider")
    func providerDefaultModel() throws {
        let dir = try folder("modelo")
        let project = try service.ensureProject(at: dir.path)
        let first = try #require(service.config.provider("ollama").models.first)
        let semModelo = try service.create(.init(project: project, prompt: nil, agent: "claude", provider: "ollama", startNow: false))
        #expect(semModelo.model == first)
        let vazio = try service.create(.init(project: project, prompt: nil, agent: "claude", provider: "ollama", model: "", startNow: false))
        #expect(vazio.model == first)
        let escolhido = try service.create(.init(project: project, prompt: nil, agent: "claude", provider: "ollama", model: "outro", startNow: false))
        #expect(escolhido.model == "outro")
        let semProvider = try service.create(.init(project: project, prompt: nil, agent: "claude", startNow: false))
        #expect(semProvider.model == nil)
    }

    @Test("conversa sumida: o plano de conversa nova não reenvia a tarefa original")
    func missingConversationOpensNewWithoutTask() throws {
        let dir = try folder("sumida")
        let project = try service.ensureProject(at: dir.path)
        let s = try service.create(.init(project: project, prompt: "tarefa original", agent: "claude", startNow: false))
        try service.setNativeId(s.id, nativeId: "antiga")
        let saved = try #require(try service.store.session(s.id))

        let (resumed, agent, _) = try service.launchPlan(for: saved, resume: true)
        #expect(resumed.argv.contains("antiga"))
        let pattern = try #require(agent.resumeMissing)
        #expect("No conversation found with session ID: antiga".firstMatch(of: try Regex(pattern)) != nil)

        let (fresh, _, newId) = try service.launchPlan(for: saved, resume: false, withoutTask: true)
        #expect(!fresh.argv.contains("antiga"))
        #expect(!fresh.argv.contains("tarefa original"))
        #expect(fresh.pendingKeys == nil)
        #expect(fresh.argv.contains(try #require(newId)))
    }

    @Test("repositório git: a sessão ganha worktree e branch próprios")
    func gitRepoGetsWorktree() throws {
        let repo = try folder("repo")
        try git(["init", "-q", "-b", "main"], in: repo)
        try "x\n".write(to: repo.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        try git(["add", "."], in: repo)
        try git(["-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "-m", "init"], in: repo)
        let project = try service.ensureProject(at: repo.path)
        let s = try service.create(.init(project: project, prompt: "corrigir login", agent: "shell", startNow: false))
        #expect(s.usesWorktree)
        #expect(s.worktreePath != project.path)
        #expect(FileManager.default.fileExists(atPath: s.worktreePath))
        #expect(s.branch?.hasPrefix("bando/corrigir-login") == true)
    }

    @Test("worktree de uma sessão aponta para o projeto do repositório, não vira projeto novo")
    func worktreeMapsToRepo() throws {
        let repo = try folder("principal")
        try git(["init", "-q", "-b", "main"], in: repo)
        try "x\n".write(to: repo.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        try git(["add", "."], in: repo)
        try git(["-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "-m", "init"], in: repo)
        let project = try service.ensureProject(at: repo.path)
        let s = try service.create(.init(project: project, prompt: "tarefa", agent: "shell", startNow: false))
        #expect(s.usesWorktree)
        let fromWorktree = try service.ensureProject(at: s.worktreePath)
        #expect(fromWorktree.id == project.id)
    }

    @Test("pasta pessoal vira o projeto Geral")
    func generalProject() throws {
        let general = try service.generalProject()
        #expect(general.isGeneral)
        #expect(general.name == Project.generalName)
        #expect(try service.ensureProject(at: NSHomeDirectory()).id == general.id)
    }

    @Test("migração v4 renomeia a pasta pessoal para Geral")
    func migrationRenamesHome() throws {
        try service.store.pool.write { db in
            var p = Project(name: "neri", path: Project.generalPath)
            try p.insert(db)
            try db.execute(sql: "DELETE FROM grdb_migrations WHERE identifier = 'v4-general-project'")
        }
        let reopened = try BandoStore(paths: paths)
        let name = try reopened.pool.read { db in
            try String.fetchOne(db, sql: "SELECT name FROM project WHERE path = ?", arguments: [Project.generalPath])
        }
        #expect(name == Project.generalName)
    }

    @Test("importação do Xirp leva sessões sem projeto para o Geral, sem custos com --so-sessoes")
    func xirpGeneralSessions() throws {
        let backup = root.appendingPathComponent("backup.json")
        let json: [String: Any] = ["version": 1, "tables": [
            "projects": [],
            "sessions": [
                ["id": "aaaa1111-0000-0000-0000-000000000000", "name": "Ideia de ERP", "project_id": NSNull(),
                 "worktree_path": NSNull(), "status": "idle", "cli_session_id": "c1"],
            ],
            "cost_records": [["id": 1, "message_id": "m1", "session_id": "aaaa1111-0000-0000-0000-000000000000",
                              "model": "claude-sonnet-4-5", "input_tokens": 10, "output_tokens": 5]],
            "session_pr_outcomes": [],
        ]]
        try JSONSerialization.data(withJSONObject: json).write(to: backup)
        let report = try XirpImporter(store: service.store).run(backup: backup, dryRun: false, sessionsOnly: true)
        #expect(report.sessionsNew == 1)
        #expect(report.skipped.isEmpty)
        let (session, project, usage) = try service.store.pool.read { db in
            (try Session.filter(Column("xirpId") == "aaaa1111-0000-0000-0000-000000000000").fetchOne(db),
             try Project.filter(Column("path") == Project.generalPath).fetchOne(db),
             try UsageRecord.fetchCount(db))
        }
        #expect(session?.projectId == project?.id)
        #expect(session?.worktreePath == Project.generalPath)
        #expect(session?.usesWorktree == false)
        #expect(usage == 0)
    }

    static let hasTmux = ExecutableLocator.shared.locate("tmux") != nil

    /// Sessão parada no estado dado, num servidor tmux só deste teste.
    func sessionInTmux(_ status: SessionStatus, running command: [String]) throws -> (Session, Tmux) {
        let dir = try folder("retomar-\(UUID().uuidString.prefix(4))")
        let project = try service.ensureProject(at: dir.path)
        var s = try service.create(.init(project: project, prompt: "", agent: "shell", useWorktree: false, startNow: false))
        let tmux = try Tmux(server: "bando-teste-\(UUID().uuidString.prefix(8))")
        s.tmuxName = "sessao"
        s.status = status
        try tmux.newSession(name: s.tmuxName, cwd: dir.path, command: command)
        return (s, tmux)
    }

    @Test("retomar depois que o agente saiu fecha o shell que sobrou no tmux", .enabled(if: SessionServiceTests.hasTmux))
    func resumeAfterExitClosesLeftoverShell() throws {
        let (s, tmux) = try sessionInTmux(.error, running: ["/bin/zsh", "-f"])
        defer { _ = try? tmux.tmux(["kill-server"]) }
        #expect(try service.isAlreadyRunning(s, tmux: tmux) == false)
        #expect(tmux.hasSession(s.tmuxName) == false)
    }

    @Test("retomar recusa quando o terminal da sessão está rodando outro programa", .enabled(if: SessionServiceTests.hasTmux))
    func resumeRefusesWhenTerminalIsBusy() throws {
        let (s, tmux) = try sessionInTmux(.error, running: ["/bin/sleep", "30"])
        defer { _ = try? tmux.tmux(["kill-server"]) }
        #expect(throws: BandoError.self) { try service.isAlreadyRunning(s, tmux: tmux) }
        #expect(tmux.hasSession(s.tmuxName))
    }

    @Test("sessão com agente vivo não é reiniciada", .enabled(if: SessionServiceTests.hasTmux))
    func liveSessionIsLeftAlone() throws {
        let (s, tmux) = try sessionInTmux(.working, running: ["/bin/zsh", "-f"])
        defer { _ = try? tmux.tmux(["kill-server"]) }
        #expect(try service.isAlreadyRunning(s, tmux: tmux))
        #expect(tmux.hasSession(s.tmuxName))
    }

    @Test("shell de login conta como terminal ocioso")
    func idleShellNames() {
        #expect(Tmux.isIdleShell("zsh", userShell: nil))
        #expect(Tmux.isIdleShell("-zsh", userShell: nil))
        #expect(Tmux.isIdleShell("xonsh", userShell: "/opt/bin/xonsh"))
        #expect(Tmux.isIdleShell("node", userShell: "/bin/zsh") == false)
        #expect(Tmux.isIdleShell("claude", userShell: "/bin/zsh") == false)
    }

    @Test("resumo pelo novo agente: o pedido manda ler a conversa exportada e escrever o handoff")
    func receiverSummaryPrompt() throws {
        let dir = try folder("repasse")
        let project = try service.ensureProject(at: dir.path)
        let s = try service.create(.init(project: project, prompt: "corrigir login", agent: "shell", startNow: false))
        let text = service.handoffPrompt(s, from: "claude", carried: .receiverSummary)
        #expect(text.contains(Handoff.conversationPath))
        #expect(text.contains(Handoff.relativePath))
        #expect(text.contains("Tarefa original: corrigir login"))
    }

    @Test("resumo pelo novo agente sem conversa exportável e sem agente rodando: segue só com a tarefa", .enabled(if: SessionServiceTests.hasTmux))
    func receiverSummaryFallsBack() throws {
        let dir = try folder("sem-conversa")
        let project = try service.ensureProject(at: dir.path)
        let s = try service.create(.init(project: project, prompt: "x", agent: "shell", startNow: false))
        let tmux = try Tmux(server: "bando-test-\(UUID().uuidString.prefix(6))")
        var messages: [String] = []
        let carried = try service.prepareHandoff(s, mode: .receiverSummary, live: false, tmux: tmux) { messages.append($0) }
        #expect(carried == HandoffMode.none)
        #expect(!FileManager.default.fileExists(atPath: Handoff.conversationURL(worktree: s.worktreePath).path))
        #expect(messages.count == 2)
    }

    @Test("worktree novo recebe os .env que o git ignora, menos os de pastas ignoradas")
    func worktreeGetsEnvFiles() throws {
        let repo = try folder("repo-env")
        try git(["init", "-q", "-b", "main"], in: repo)
        let fm = FileManager.default
        try fm.createDirectory(at: repo.appendingPathComponent("api"), withIntermediateDirectories: true)
        try fm.createDirectory(at: repo.appendingPathComponent("node_modules/pkg"), withIntermediateDirectories: true)
        try ".env*\n!.env.example\nnode_modules/\n".write(to: repo.appendingPathComponent(".gitignore"), atomically: true, encoding: .utf8)
        try "A=1\n".write(to: repo.appendingPathComponent(".env.example"), atomically: true, encoding: .utf8)
        try "x\n".write(to: repo.appendingPathComponent("api/main.py"), atomically: true, encoding: .utf8)
        try git(["add", "."], in: repo)
        try git(["-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "-m", "init"], in: repo)
        for f in [".env", ".env-all", "api/.env", "node_modules/pkg/.env"] {
            try "SEGREDO=1\n".write(to: repo.appendingPathComponent(f), atomically: true, encoding: .utf8)
        }
        // .worktreeinclude: leva outros ignorados (aqui, o modelo local), não o node_modules.
        try "models/*.bin\n".write(to: repo.appendingPathComponent(".worktreeinclude"), atomically: true, encoding: .utf8)
        try fm.createDirectory(at: repo.appendingPathComponent("models"), withIntermediateDirectories: true)
        try "bin\n".write(to: repo.appendingPathComponent("models/local.bin"), atomically: true, encoding: .utf8)
        try "models/\n".write(to: repo.appendingPathComponent(".git/info/exclude"), atomically: true, encoding: .utf8)
        let project = try service.ensureProject(at: repo.path)
        let s = try service.create(.init(project: project, prompt: "env", agent: "shell", startNow: false))
        let wt = URL(fileURLWithPath: s.worktreePath)
        for f in [".env", ".env-all", "api/.env", ".env.example", "models/local.bin"] {
            #expect(fm.fileExists(atPath: wt.appendingPathComponent(f).path), "\(f) no worktree")
        }
        #expect(!fm.fileExists(atPath: wt.appendingPathComponent("node_modules").path))
    }

    @Test("branch automático ganha o nome do título; enviado ou renomeado à mão não muda")
    func branchFollowsTitle() throws {
        let repo = try folder("repo-branch")
        try git(["init", "-q", "-b", "main"], in: repo)
        try "x\n".write(to: repo.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        try git(["add", "."], in: repo)
        try git(["-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "-m", "init"], in: repo)
        let project = try service.ensureProject(at: repo.path)
        let s = try service.create(.init(project: project, prompt: "veja o veniti pfvr, quero que seja irreconhecível", agent: "shell", startNow: false))
        let id4 = String(s.id.prefix(4))
        #expect(s.branch == "bando/veniti-seja-irreconhecivel-\(id4)")
        service.renameAutoBranch(s.id, title: "Novo robô Veniti")
        let renamed = try #require(try service.store.session(s.id))
        #expect(renamed.branch == "bando/novo-robo-veniti-\(id4)")
        #expect(try Git().currentBranch(s.worktreePath) == "bando/novo-robo-veniti-\(id4)")
        // Segunda vez não mexe: o nome já não é o automático.
        service.renameAutoBranch(s.id, title: "Outro título")
        #expect(try service.store.session(s.id)?.branch == "bando/novo-robo-veniti-\(id4)")
    }

    @Test("repositório sem commit: a sessão roda na pasta, sem worktree, em vez de falhar")
    func repoWithoutCommits() throws {
        let repo = try folder("sem-commit")
        try git(["init", "-q", "-b", "master"], in: repo)
        try "x\n".write(to: repo.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        try git(["add", "."], in: repo)
        let project = try service.ensureProject(at: repo.path)
        let s = try service.create(.init(project: project, prompt: "primeira tarefa", agent: "shell", startNow: false))
        #expect(s.usesWorktree == false)
        #expect(s.worktreePath == project.path)
    }
}
