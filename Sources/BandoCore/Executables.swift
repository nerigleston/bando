import Foundation

/// Acha executáveis do jeito que o terminal do usuário acharia.
///
/// Um app aberto pelo Finder herda um PATH mínimo. Por isso o PATH vem do shell
/// do usuário (login e interativo, como o terminal dele) e só depois do processo
/// e de pastas comuns de instalação de CLIs. A ordem importa: com duas cópias da
/// mesma CLI (ex.: uma do brew e outra do npm), vale a que o terminal usaria.
public final class ExecutableLocator: @unchecked Sendable {
    public static let shared = ExecutableLocator()

    private let lock = NSLock()
    private var cachedDirs: [String]?
    private let environment: [String: String]

    public init(environment: [String: String] = ProcessInfo.processInfo.environment) {
        self.environment = environment
    }

    /// Pastas de busca, sem repetição, na ordem de prioridade.
    public var searchDirectories: [String] {
        lock.lock(); defer { lock.unlock() }
        if let cachedDirs { return cachedDirs }
        let dirs = Self.buildDirectories(environment: environment)
        cachedDirs = dirs
        return dirs
    }

    /// Relê o PATH do shell do usuário. Serve depois de instalar ou atualizar uma
    /// CLI, ou de mudar o `.zshrc`, sem fechar o app. Quem chama `locate` durante a
    /// releitura continua usando a lista anterior.
    public func refresh() {
        let dirs = Self.buildDirectories(environment: environment)
        lock.lock(); cachedDirs = dirs; lock.unlock()
    }

    static func buildDirectories(environment: [String: String]) -> [String] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var dirs: [String] = []
        // 1. O PATH que o terminal do usuário enxerga.
        dirs += shellPath(shell: environment["SHELL"]).split(separator: ":").map(String.init)
        // 2. O do processo: no app aberto pelo Finder é mínimo; na CLI dentro do tmux
        //    pode ser de quando o servidor subiu, por isso vem depois do shell.
        dirs += (environment["PATH"] ?? "").split(separator: ":").map(String.init)
        // 3. Pastas comuns, para o caso de o shell não responder.
        dirs += [
            "\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin",
            "\(home)/.bun/bin", "\(home)/.cargo/bin", "\(home)/go/bin",
            "\(home)/.opencode/bin", "\(home)/.npm-global/bin",
            "/usr/bin", "/bin",
        ]
        var seen = Set<String>()
        return dirs.filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    /// PATH completo para passar aos processos filhos (agentes).
    public var pathValue: String { searchDirectories.joined(separator: ":") }

    /// Caminho absoluto de `name`, ou nil se não achar. Aceita caminho absoluto
    /// e `~/`.
    public func locate(_ name: String) -> String? {
        let fm = FileManager.default
        if name.hasPrefix("/") || name.hasPrefix("~/") {
            let path = (name as NSString).expandingTildeInPath
            return fm.isExecutableFile(atPath: path) ? path : nil
        }
        for dir in searchDirectories {
            let path = (dir as NSString).appendingPathComponent(name)
            if fm.isExecutableFile(atPath: path) { return path }
        }
        return nil
    }

    /// Primeira linha não vazia de `<exe> <args>`, com limite de tempo.
    public func version(of executable: String, args: [String], timeout: TimeInterval = 5) -> String? {
        guard !args.isEmpty else { return nil }
        guard let out = Self.run(executable, args, timeout: timeout, environment: ["PATH": pathValue, "NO_COLOR": "1"]) else {
            return nil
        }
        return out
            .replacingOccurrences(of: #"\u{1B}\[[0-9;]*[A-Za-z]"#, with: "", options: .regularExpression)
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            // Ignora avisos de runtime (ex.: "(node:123) Warning: ...") que
            // algumas CLIs imprimem antes da versão.
            .first { !$0.isEmpty && !$0.hasPrefix("(node:") && !$0.localizedCaseInsensitiveContains("warning") }
    }

    static let pathBegin = "__BANDO_PATH_BEGIN__"
    static let pathEnd = "__BANDO_PATH_END__"

    /// PATH do shell do usuário. Primeiro o interativo de login (`-l -i`), que lê o
    /// `.zshrc`/`.bashrc` onde ficam `nvm`, `~/.local/bin` e afins: é o PATH do terminal.
    /// Se ele não responder (rc que trava ou troca de shell), cai no de login sem `-i`.
    static func shellPath(shell: String?) -> String {
        let shell = shell.flatMap { $0.isEmpty ? nil : $0 } ?? "/bin/zsh"
        // Marcadores separam o PATH do que o rc imprimir (avisos, prompt).
        let script = "printf '%s' '\(pathBegin)'; printf '%s' \"$PATH\"; printf '%s' '\(pathEnd)'"
        if let out = run(shell, ["-l", "-i", "-c", script], timeout: 5, environment: ["BANDO_PATH_PROBE": "1"]),
           let path = extractPath(from: out), !path.isEmpty {
            return path
        }
        return loginShellPath(shell: shell)
    }

    /// Texto entre os marcadores de `shellPath`, ignorando o que vier antes e depois.
    static func extractPath(from output: String) -> String? {
        guard let begin = output.range(of: pathBegin),
              let end = output.range(of: pathEnd, range: begin.upperBound..<output.endIndex) else { return nil }
        return String(output[begin.upperBound..<end.lowerBound])
    }

    static func loginShellPath(shell: String?) -> String {
        let shell = shell.flatMap { $0.isEmpty ? nil : $0 } ?? "/bin/zsh"
        // -l carrega o perfil de login (onde ficam brew shellenv, nvm etc.).
        return run(shell, ["-l", "-c", "printf '%s' \"$PATH\""], timeout: 3, environment: nil) ?? ""
    }

    /// Roda um processo e devolve stdout (com stderr junto). Nil em erro ou timeout.
    static func run(_ executable: String, _ args: [String], timeout: TimeInterval, environment: [String: String]?) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = args
        if let environment {
            var env = ProcessInfo.processInfo.environment
            env.merge(environment) { _, new in new }
            process.environment = env
        }
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { return nil }

        let done = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in done.signal() }
        // Lê enquanto roda para não travar com saída grande.
        let output = LockedBox(Data())
        let readDone = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            output.value = pipe.fileHandleForReading.readDataToEndOfFile()
            readDone.signal()
        }
        if done.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            _ = done.wait(timeout: .now() + 1)
            return nil
        }
        _ = readDone.wait(timeout: .now() + 1)
        return String(data: output.value, encoding: .utf8)
    }
}

/// Estado de instalação de um agente.
public struct AgentAvailability: Sendable {
    public var agent: AgentDefinition
    public var path: String?
    public var version: String?
    public var isInstalled: Bool { path != nil }
}

extension AgentDefinition {
    /// Primeira palavra de `cmd`, com `$VAR` expandido. Ex.: "goose session" → "goose".
    public func executableName(environment: [String: String] = ProcessInfo.processInfo.environment) -> String {
        let expanded = LaunchPlan.expandEnvironment(cmd, environment: environment)
        return expanded.split(separator: " ").first.map(String.init) ?? expanded
    }

    public func availability(locator: ExecutableLocator = .shared, probeVersion: Bool = true) -> AgentAvailability {
        let path = locator.locate(executableName())
        let version = (probeVersion && path != nil) ? locator.version(of: path!, args: versionArgs) : nil
        return AgentAvailability(agent: self, path: path, version: version)
    }
}

/// Valor mutável compartilhado entre threads, protegido por lock.
public final class LockedBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var _value: T
    public init(_ value: T) { _value = value }
    public var value: T {
        get { lock.lock(); defer { lock.unlock() }; return _value }
        set { lock.lock(); _value = newValue; lock.unlock() }
    }
    public func mutate(_ f: (inout T) -> Void) { lock.lock(); f(&_value); lock.unlock() }
}
