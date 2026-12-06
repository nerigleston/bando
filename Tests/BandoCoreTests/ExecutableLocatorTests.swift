@testable import BandoCore
import Foundation
import Testing

/// Pasta temporária com um "shell" de mentira, que responde o PATH como o `zsh -l -i -c`
/// (quando recebe `-i`) e como o `zsh -l -c` (quando não recebe).
private struct FakeShell {
    let root: URL
    var shell: URL { root.appendingPathComponent("fake-shell") }
    var interactivePathFile: URL { root.appendingPathComponent("interactive.txt") }
    var loginPathFile: URL { root.appendingPathComponent("login.txt") }

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("bando-locator-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let script = """
        #!/bin/sh
        dir="$(dirname "$0")"
        case "$*" in
          *" -i "*)
            echo "aviso do .zshrc antes do PATH"
            printf '%s' '\(ExecutableLocator.pathBegin)'
            cat "$dir/interactive.txt" 2>/dev/null
            printf '%s' '\(ExecutableLocator.pathEnd)'
            echo "texto depois"
            ;;
          *) cat "$dir/login.txt" ;;
        esac
        """
        try script.write(to: shell, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: shell.path)
    }

    func setInteractivePath(_ value: String) throws { try value.write(to: interactivePathFile, atomically: true, encoding: .utf8) }
    func setLoginPath(_ value: String) throws { try value.write(to: loginPathFile, atomically: true, encoding: .utf8) }

    /// Cria `<pasta>/<name>` executável e devolve a pasta.
    func makeBin(_ folder: String, tool name: String) throws -> String {
        let dir = root.appendingPathComponent(folder)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let exe = dir.appendingPathComponent(name)
        try "#!/bin/sh\necho \(folder)\n".write(to: exe, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: exe.path)
        return dir.path
    }

    func locator(processPath: String = "/usr/bin:/bin") -> ExecutableLocator {
        ExecutableLocator(environment: ["SHELL": shell.path, "PATH": processPath])
    }

    func cleanup() { try? FileManager.default.removeItem(at: root) }
}

@Suite("Localizar executáveis")
struct ExecutableLocatorTests {
    @Test("o PATH do shell interativo vence o de login quando há duas cópias da CLI")
    func interactivePathWins() throws {
        let fake = try FakeShell()
        defer { fake.cleanup() }
        let old = try fake.makeBin("brew", tool: "agente")
        let new = try fake.makeBin("npm", tool: "agente")
        try fake.setLoginPath("\(old)")
        try fake.setInteractivePath("\(new):\(old)")

        let found = fake.locator().locate("agente")
        #expect(found == "\(new)/agente")
    }

    @Test("o PATH do shell vem antes do PATH do processo")
    func shellBeforeProcessPath() throws {
        let fake = try FakeShell()
        defer { fake.cleanup() }
        let stale = try fake.makeBin("antigo", tool: "agente")
        let fresh = try fake.makeBin("novo", tool: "agente")
        try fake.setInteractivePath(fresh)
        try fake.setLoginPath(fresh)

        let found = fake.locator(processPath: stale).locate("agente")
        #expect(found == "\(fresh)/agente")
    }

    @Test("sem resposta do shell interativo, usa o PATH de login")
    func fallsBackToLoginPath() throws {
        let fake = try FakeShell()
        defer { fake.cleanup() }
        let bin = try fake.makeBin("login", tool: "agente")
        try fake.setLoginPath(bin)
        // Sem interactive.txt o PATH entre os marcadores sai vazio.

        let found = fake.locator().locate("agente")
        #expect(found == "\(bin)/agente")
    }

    @Test("refresh enxerga uma pasta que entrou no PATH depois da primeira leitura")
    func refreshPicksUpNewDirectory() throws {
        let fake = try FakeShell()
        defer { fake.cleanup() }
        let first = try fake.makeBin("primeira", tool: "agente")
        let second = try fake.makeBin("segunda", tool: "agente")
        try fake.setInteractivePath(first)
        let locator = fake.locator()
        #expect(locator.locate("agente") == "\(first)/agente")

        // O usuário passa a ter a cópia nova na frente (ex.: instalou por outro gerenciador).
        try fake.setInteractivePath("\(second):\(first)")
        #expect(locator.locate("agente") == "\(first)/agente")
        locator.refresh()
        #expect(locator.locate("agente") == "\(second)/agente")
    }

    @Test("o texto que o rc imprime antes e depois não entra no PATH")
    func ignoresRcNoise() {
        let output = "Last login: hoje\n\(ExecutableLocator.pathBegin)/a:/b\(ExecutableLocator.pathEnd)\ntchau\n"
        #expect(ExecutableLocator.extractPath(from: output) == "/a:/b")
        #expect(ExecutableLocator.extractPath(from: "sem marcadores") == nil)
    }
}
