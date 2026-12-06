import Foundation
import GRDB

/// Estado de uma sessão. A ordem de `urgency` define a lateral do app.
public enum SessionStatus: String, Codable, Sendable, CaseIterable, DatabaseValueConvertible {
    /// Esperando outra sessão terminar (`depends_on`).
    case queued
    case starting
    case working
    /// Pedindo permissão ou resposta.
    case waiting
    /// Terminou a vez e há mudanças no worktree que você ainda não viu.
    case review
    /// Terminou a vez sem mudança nova.
    case idle
    /// Parada pelo usuário (o tmux foi encerrado).
    case stopped
    /// O agente saiu com código 0.
    case exited
    /// O agente saiu com erro ou não conseguiu iniciar.
    case error

    /// Sessão com processo vivo no tmux.
    public var isLive: Bool {
        switch self {
        case .starting, .working, .waiting, .review, .idle: true
        default: false
        }
    }

    /// Para a fila: a sessão pai "terminou" quando concluiu a primeira vez.
    public var releasesDependents: Bool {
        switch self {
        case .review, .idle, .exited, .stopped: true
        default: false
        }
    }

    public var label: String {
        switch self {
        case .queued: "na fila"
        case .starting: "iniciando"
        case .working: "trabalhando"
        case .waiting: "esperando você"
        case .review: "pronto para revisar"
        case .idle: "ocioso"
        case .stopped: "parado"
        case .exited: "encerrado"
        case .error: "erro"
        }
    }

    /// Menor = mais urgente.
    public var urgency: Int {
        switch self {
        case .waiting: 0
        case .error: 1
        case .review: 2
        case .working, .starting: 3
        case .queued: 4
        case .idle: 5
        case .stopped, .exited: 6
        }
    }
}

public struct Project: Codable, Sendable, Identifiable, Hashable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "project"

    /// Pasta pessoal: sessões abertas fora de um repositório ficam no projeto
    /// "Geral", que aponta para ela (sem worktree).
    public static var generalPath: String { URL(fileURLWithPath: NSHomeDirectory()).standardizedFileURL.path }
    public static let generalName = "Geral"
    public var isGeneral: Bool { path == Project.generalPath }

    public var id: String
    public var name: String
    public var path: String
    public var defaultAgent: String?
    public var defaultProvider: String?
    public var baseBranch: String?
    /// Roda no worktree novo antes do agente (copiar .env, instalar dependências).
    public var setupScript: String?
    /// Pasta dos worktrees; nil = `<pai>/.bando-worktrees/<repo>`.
    public var worktreeRoot: String?
    public var xirpId: String?
    public var createdAt: Date
    public var lastUsedAt: Date?

    public init(id: String = UUID().uuidString.lowercased(), name: String, path: String,
                defaultAgent: String? = nil, defaultProvider: String? = nil, baseBranch: String? = nil,
                setupScript: String? = nil, worktreeRoot: String? = nil, xirpId: String? = nil,
                createdAt: Date = Date(), lastUsedAt: Date? = nil) {
        self.id = id; self.name = name; self.path = path
        self.defaultAgent = defaultAgent; self.defaultProvider = defaultProvider
        self.baseBranch = baseBranch; self.setupScript = setupScript; self.worktreeRoot = worktreeRoot
        self.xirpId = xirpId; self.createdAt = createdAt; self.lastUsedAt = lastUsedAt
    }
}

public struct Session: Codable, Sendable, Identifiable, Hashable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "session"

    public var id: String
    public var projectId: String
    public var name: String
    public var prompt: String?
    public var agent: String
    public var provider: String?
    public var model: String?
    public var worktreePath: String
    public var branch: String?
    public var baseBranch: String?
    public var usesWorktree: Bool
    public var tmuxName: String
    /// Servidor tmux: "bando" (próprio) ou "default" (sessão adotada do Xirp).
    public var tmuxServer: String
    /// ID da conversa no agente, para retomar.
    public var nativeId: String?
    public var status: SessionStatus
    public var statusDetail: String?
    public var exitCode: Int?
    public var dependsOn: String?
    public var xirpId: String?
    public var createdAt: Date
    public var updatedAt: Date
    public var statusChangedAt: Date
    public var finishedAt: Date?
    /// Momento em que o usuário viu a sessão por último (limpa `review`).
    public var seenAt: Date?
    /// Fixada no topo da lateral.
    public var pinned: Bool = false
    /// Escondida da lateral (continua existindo e aparece na busca).
    public var hidden: Bool = false
    /// Nome dado pelo usuário (renomear): títulos automáticos não o substituem.
    public var customName: Bool = false
    /// Compressor escolhido para a sessão (ID do catálogo); nil = sem compressão.
    public var compressor: String?
    /// Equipe multi-agente à qual a sessão pertence (nil = sessão avulsa).
    public var teamId: String?
    /// Identificador do papel na equipe (ex.: "orchestrator", "reviewer").
    public var roleId: String?
    /// Título legível do papel exibido no Canvas e na lateral.
    public var roleTitle: String?
    /// Responsabilidades atribuídas a esta sessão (pré-definidas ou pelo orquestrador).
    public var responsibilities: String?
    /// true quando esta sessão coordena as demais da equipe.
    public var isOrchestrator: Bool = false
    /// ID da sessão dona do worktree quando esta sessão compartilha worktree.
    public var worktreeSourceId: String?
    /// Posição X no Canvas da equipe.
    public var canvasX: Double?
    /// Posição Y no Canvas da equipe.
    public var canvasY: Double?
    /// Largura personalizada do nó no Canvas (nil = padrão).
    public var canvasWidth: Double?
    /// Altura personalizada do nó no Canvas (nil = padrão).
    public var canvasHeight: Double?
    /// Sessão que delegou a tarefa em andamento e espera o retorno (nil = ninguém espera).
    public var reportTo: String?

    public init(id: String = UUID().uuidString.lowercased(), projectId: String, name: String, prompt: String?,
                agent: String, provider: String?, model: String?, worktreePath: String, branch: String?,
                baseBranch: String?, usesWorktree: Bool, tmuxName: String, tmuxServer: String = "bando",
                nativeId: String? = nil, status: SessionStatus, dependsOn: String? = nil, xirpId: String? = nil,
                createdAt: Date = Date()) {
        self.id = id; self.projectId = projectId; self.name = name; self.prompt = prompt
        self.agent = agent; self.provider = provider; self.model = model
        self.worktreePath = worktreePath; self.branch = branch; self.baseBranch = baseBranch
        self.usesWorktree = usesWorktree; self.tmuxName = tmuxName; self.tmuxServer = tmuxServer
        self.nativeId = nativeId; self.status = status; self.dependsOn = dependsOn; self.xirpId = xirpId
        self.createdAt = createdAt; self.updatedAt = createdAt; self.statusChangedAt = createdAt
    }

    public var shortId: String { String(id.prefix(8)) }
}

/// Histórico: cada mudança de estado e cada hook. É a base dos relatórios.
public struct SessionEvent: Codable, Sendable, FetchableRecord, MutablePersistableRecord {
    public static let databaseTableName = "event"

    public var id: Int64?
    public var sessionId: String
    public var kind: String
    public var status: SessionStatus?
    public var detail: String?
    public var at: Date
    /// Outro lado da comunicação entre agentes (nil nos demais eventos).
    public var peerId: String?

    public init(sessionId: String, kind: String, status: SessionStatus? = nil, detail: String? = nil,
                at: Date = Date(), peerId: String? = nil) {
        self.sessionId = sessionId; self.kind = kind; self.status = status; self.detail = detail; self.at = at
        self.peerId = peerId
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) { id = inserted.rowID }
}

/// Tokens e custo (importados do Xirp ou lidos dos transcripts).
public struct UsageRecord: Codable, Sendable, FetchableRecord, MutablePersistableRecord {
    public static let databaseTableName = "usage"

    public var id: Int64?
    public var sessionId: String?
    public var agent: String?
    public var provider: String?
    public var model: String?
    public var inputTokens: Int
    public var outputTokens: Int
    public var cacheRead: Int
    public var cacheWrite: Int
    public var costUsd: Double
    public var at: Date
    /// Chave de deduplicação (ex.: "xirp:<id>").
    public var sourceKey: String?

    public mutating func didInsert(_ inserted: InsertionSuccess) { id = inserted.rowID }
}

public struct PullRequestRecord: Codable, Sendable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "pullRequest"

    public var id: String
    public var sessionId: String?
    public var host: String?
    public var repoOwner: String?
    public var repoName: String?
    public var number: Int?
    public var headBranch: String?
    public var state: String?
    public var createdAt: Date?
    public var mergedAt: Date?
}

/// Equipe multi-agente vinculada a um projeto.
public struct TeamRecord: Codable, Sendable, Identifiable, Hashable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "team"

    public var id: String
    public var projectId: String
    public var name: String
    public var goal: String?
    public var templateId: String?
    public var createdAt: Date
    public var updatedAt: Date

    public init(id: String = UUID().uuidString.lowercased(), projectId: String, name: String,
                goal: String? = nil, templateId: String? = nil, createdAt: Date = Date()) {
        self.id = id
        self.projectId = projectId
        self.name = name
        self.goal = goal
        self.templateId = templateId
        self.createdAt = createdAt
        self.updatedAt = createdAt
    }

    public var shortId: String { String(id.prefix(8)) }
}

/// Ligação direcionada entre duas sessões no Canvas de uma equipe.
public struct TeamEdgeRecord: Codable, Sendable, Identifiable, Hashable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "teamEdge"

    public var id: String
    public var teamId: String
    public var fromSessionId: String
    public var toSessionId: String
    public var kind: TeamEdgeKind
    public var label: String?
    public var lastDirection: TeamEdgeDirection?
    public var lastActivityAt: Date?
    public var interactionCount: Int = 0
    public var createdAt: Date

    public init(id: String = UUID().uuidString.lowercased(), teamId: String, fromSessionId: String,
                toSessionId: String, kind: TeamEdgeKind, label: String? = nil,
                lastDirection: TeamEdgeDirection? = nil, lastActivityAt: Date? = nil,
                interactionCount: Int = 0, createdAt: Date = Date()) {
        self.id = id
        self.teamId = teamId
        self.fromSessionId = fromSessionId
        self.toSessionId = toSessionId
        self.kind = kind
        self.label = label
        self.lastDirection = lastDirection
        self.lastActivityAt = lastActivityAt
        self.interactionCount = interactionCount
        self.createdAt = createdAt
    }
}
