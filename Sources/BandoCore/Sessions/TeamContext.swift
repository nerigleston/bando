import Foundation

/// Monta o contexto da equipe entregue ao agente no início da sessão
/// (arquivo `.bando/team-<id>.md` + preâmbulo estruturado do prompt).
public enum TeamContext {
    /// Início da mensagem que o Bando cola no terminal de quem delegou.
    public static let retornoPrefix = "[Bando · retorno da equipe]"

    public static func relativePath(teamId: String) -> String {
        ".bando/team-\(String(teamId.prefix(8))).md"
    }

    /// Grava o resumo vivo da equipe no worktree da sessão para o agente consultar.
    @discardableResult
    public static func writeContextFile(
        for session: Session,
        team: TeamRecord,
        members: [Session],
        edges: [TeamEdgeRecord],
        config: BandoConfig
    ) -> URL? {
        let rel = relativePath(teamId: team.id)
        let url = URL(fileURLWithPath: session.worktreePath).appendingPathComponent(rel)
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            Handoff.ensureIgnored(worktree: session.worktreePath)
            let body = renderMarkdown(for: session, team: team, members: members, edges: edges, config: config)
            try body.write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            return nil
        }
    }

    public static func renderMarkdown(
        for session: Session,
        team: TeamRecord,
        members: [Session],
        edges: [TeamEdgeRecord],
        config: BandoConfig
    ) -> String {
        var lines: [String] = []
        lines.append("# Equipe: \(team.name) (\(team.shortId))")
        if let goal = team.goal, !goal.isEmpty {
            lines.append("")
            lines.append("**Objetivo geral:** \(goal)")
        }
        lines.append("")
        lines.append("## Seu papel nesta equipe")
        let roleName = session.roleTitle ?? session.name
        lines.append("- **Sessão:** `\(session.shortId)` (\(roleName)\(session.isOrchestrator ? " — Orquestrador" : ""))")
        let agentName = config.agents[session.agent]?.name ?? session.agent
        let providerLabel = session.provider.map { config.providers[$0]?.name ?? $0 } ?? "Conta do agente"
        let modelLabel = session.model ?? "padrão"
        lines.append("- **Runtime:** \(agentName) · \(providerLabel) · \(modelLabel)")
        lines.append("- **Worktree:** `\(session.worktreePath)`" + (session.branch.map { " (branch `\($0)`)" } ?? ""))
        if let resp = session.responsibilities, !resp.isEmpty {
            lines.append("- **Responsabilidades:** \(resp)")
        }

        let peers = members.filter { $0.id != session.id }
        lines.append("")
        lines.append("## Membros conectados")
        if peers.isEmpty {
            lines.append("_Nenhum outro membro conectado no momento._")
        } else {
            for m in peers {
                let mRole = m.roleTitle ?? m.name
                let mAgent = config.agents[m.agent]?.name ?? m.agent
                let mProv = m.provider.map { config.providers[$0]?.name ?? $0 } ?? "padrão"
                let mModel = m.model ?? "padrão"
                let relation = edges
                    .filter { ($0.fromSessionId == session.id && $0.toSessionId == m.id) || ($0.toSessionId == session.id && $0.fromSessionId == m.id) }
                    .map { e in e.fromSessionId == session.id ? "→ \(e.kind.rawValue)" : "← \(e.kind.rawValue)" }
                    .joined(separator: ", ")
                let relInfo = relation.isEmpty ? "" : " [\(relation)]"
                let wt = m.worktreeSourceId != nil ? "worktree compartilhado" : (m.branch ?? m.worktreePath)
                lines.append("- **`\(m.shortId)` \(mRole)**\(m.isOrchestrator ? " (Orquestrador)" : "")\(relInfo): `\(mAgent)` · `\(mProv)` · `\(mModel)` — estado: `\(m.status.label)` — \(wt)")
                if let r = m.responsibilities, !r.isEmpty {
                    lines.append("  Responsabilidade: \(r)")
                }
            }
        }

        lines.append("")
        lines.append("## Como coordenar a equipe")
        if config.agents[session.agent]?.mcp != nil {
            lines.append("Você tem o servidor MCP `bando-team` disponível (`team_list_members`, `team_spawn_member`, `team_delegate`, `team_read_output`, `team_stop_member`).")
        }
        lines.append("Você também pode usar os comandos CLI do Bando no terminal:")
        lines.append("- `bando team show \(team.shortId)` — ver membros, papéis e estados")
        lines.append("- `bando team delegate <id-ou-papel> \"<tarefa>\" --team \(team.shortId)` — delegar tarefa para um membro")
        lines.append("- `bando team report \"<resumo>\"`: devolve o resultado ao membro que delegou a tarefa")
        lines.append("- `bando team add \(team.shortId) --role \"<papel>\" --agent <agente> --provider <provider> --model <modelo> --responsibilities \"<escopo>\" --prompt \"<tarefa>\"` — criar novo especialista na equipe")
        lines.append("- `bando team output <id-ou-papel> --team \(team.shortId)` — ler últimas linhas do terminal de outro membro")
        lines.append("")
        lines.append("## Como a resposta volta")
        lines.append("- **Quem delega:** delegue a todos os membros de uma vez (`team_delegate` com o campo `tasks`), encerre a sua vez e espere. Quando um membro termina, o Bando cola o resultado no seu terminal como uma mensagem iniciada por `\(retornoPrefix)`. Não fique consultando o estado nem repetindo `team_read_output` em laço; use essa ferramenta só quando faltar detalhe.")
        lines.append("- **Quem recebe a tarefa:** trabalhe e termine com um resumo curto do resultado (o que fez, arquivos, pendências). O Bando devolve o fim do seu terminal ao delegante quando você encerra a vez. Para mandar um texto exato, rode `bando team report \"<resumo>\"`.")
        lines.append("")
        return lines.joined(separator: "\n")
    }

    /// Monta o prompt inicial combinado para uma sessão pertencente a uma equipe.
    public static func enrichedPrompt(
        basePrompt: String?,
        for session: Session,
        team: TeamRecord,
        contextFileRelativePath: String?
    ) -> String? {
        var parts: [String] = []
        let role = session.roleTitle ?? session.name
        var header = "[Modo Equipe · \(team.name)] Seu papel: \(role)\(session.isOrchestrator ? " (Orquestrador)" : "")."
        if let goal = team.goal, !goal.isEmpty {
            header += " Objetivo geral: \(goal)."
        }
        parts.append(header)
        if let resp = session.responsibilities, !resp.isEmpty {
            parts.append("Suas responsabilidades:\n\(resp)")
        }
        if let contextFileRelativePath {
            parts.append("Consulte o arquivo `\(contextFileRelativePath)` para ver os membros conectados, providers/modelos e comandos de coordenação da equipe.")
        }
        if let base = basePrompt?.trimmingCharacters(in: .whitespacesAndNewlines), !base.isEmpty {
            parts.append("Tarefa:\n\(base)")
        } else if session.isOrchestrator {
            parts.append("Analise o objetivo e coordene a equipe ativamente: envie tarefas concretas aos especialistas conectados usando `team_delegate` (ou `bando team delegate`), com várias tarefas de uma vez quando forem independentes. Depois encerre a sua vez: o resultado de cada especialista volta sozinho ao seu terminal numa mensagem `\(retornoPrefix)`. Consolide os resultados; use `team_read_output` só quando precisar de mais detalhe.")
        }
        return parts.joined(separator: "\n\n")
    }

    // MARK: - Retorno entre agentes

    /// Fim do terminal sem a moldura do agente: tira linhas vazias e as que só
    /// têm traços de caixa, e limita linhas e caracteres (fica o final, onde está a resposta).
    public static func cleanTail(_ screen: String, maxLines: Int = 28, maxChars: Int = 1800) -> String {
        let decoration = CharacterSet(charactersIn: "─━│┃┌┐└┘├┤┬┴┼╭╮╰╯═║╔╗╚╝╠╣╦╩╬▀▄█▌▐ \t\u{00A0}")
        var lines = screen
            .split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            .map { String($0).replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression) }
            .filter { line in
                !line.isEmpty && !line.unicodeScalars.allSatisfy { decoration.contains($0) }
            }
        if lines.count > maxLines { lines = Array(lines.suffix(maxLines)) }
        var text = lines.joined(separator: "\n")
        if text.count > maxChars {
            text = "…" + String(text.suffix(maxChars))
        }
        return text
    }

    /// Mensagem colada no terminal de quem delegou, com o resultado de um ou mais membros.
    public static func reportMessage(_ reports: [(role: String, shortId: String, status: String, summary: String?, tail: String)]) -> String {
        var lines: [String] = []
        let plural = reports.count > 1
        lines.append("\(retornoPrefix) \(plural ? "Resultados das tarefas que você delegou:" : "Resultado da tarefa que você delegou:")")
        for r in reports {
            lines.append("")
            lines.append("▸ \(r.role) (`\(r.shortId)`) · \(r.status)")
            if let summary = r.summary, !summary.isEmpty {
                lines.append(summary)
            } else if r.tail.isEmpty {
                lines.append("(terminal sem saída visível)")
            } else {
                lines.append("Fim do terminal:")
                lines.append(r.tail)
            }
        }
        lines.append("")
        lines.append("Continue o plano: delegue o próximo passo com `team_delegate` ou consolide o resultado. Para mais linhas de um membro, use `team_read_output`.")
        return lines.joined(separator: "\n")
    }
}
