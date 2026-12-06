import Foundation

/// Ponto no plano do Canvas. Independe de AppKit e SwiftUI para dar para testar.
public struct RoutePoint: Equatable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

/// Retângulo de um nó no mesmo plano.
public struct RouteRect: Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public var minX: Double { x }
    public var maxX: Double { x + width }
    public var minY: Double { y }
    public var maxY: Double { y + height }
    public var midY: Double { y + height / 2 }
}

/// Traça as ligações do Canvas só com segmentos horizontais e verticais,
/// com cantos de 90 graus (sem curva).
///
/// A linha sai pela direita do nó de origem e entra pela esquerda do nó de
/// destino. Quando o destino está à direita, o caminho é uma escada de três
/// trechos. Quando está atrás ou colado, o caminho contorna os dois nós por uma
/// faixa livre (entre eles, se houver espaço, ou por fora).
public enum OrthogonalRouter {
    /// Trecho reto que sai da porta antes de virar.
    public static let stub: Double = 22
    /// Folga entre a faixa de contorno e os nós.
    public static let margin: Double = 28

    /// Pontos do caminho, do início ao fim, sem repetição nem ponto no meio de reta.
    ///
    /// Gera os caminhos possíveis (escada à direita, ou contorno por uma faixa livre) e fica com
    /// o que cruza menos nós e, entre esses, o mais curto.
    /// - Parameters:
    ///   - lane: deslocamento em pontos para separar ligações paralelas entre o mesmo par.
    ///   - obstacles: os demais nós do Canvas, que a linha evita quando há caminho livre.
    public static func route(
        from start: RoutePoint,
        to end: RoutePoint,
        source: RouteRect,
        target: RouteRect,
        lane: Double = 0,
        stub: Double = OrthogonalRouter.stub,
        margin: Double = OrthogonalRouter.margin,
        obstacles: [RouteRect] = []
    ) -> [RoutePoint] {
        let dx = end.x - start.x
        var candidates: [[RoutePoint]] = []

        if dx >= 2 * stub {
            if abs(start.y - end.y) < 0.5 {
                candidates.append([start, RoutePoint(x: end.x, y: start.y)])
            } else {
                let lo = start.x + stub
                let hi = end.x - stub
                let mid = start.x + dx / 2 + lane
                // Testa o meio e vai abrindo para os lados, de 16 em 16 pontos.
                let reach = max(mid - lo, hi - mid, 0)
                var offsets: [Double] = [0]
                var k = 1.0
                while k * 16 <= reach + 16 {
                    offsets.append(k * 16)
                    offsets.append(-k * 16)
                    k += 1
                }
                for off in offsets {
                    let x = min(max(mid + off, lo), hi)
                    candidates.append([start, RoutePoint(x: x, y: start.y), RoutePoint(x: x, y: end.y), end])
                }
            }
        }

        // Contorno: sai pela direita, corre por uma faixa horizontal e entra pela esquerda do destino.
        let exitX = start.x + stub
        let entryX = end.x - stub
        for laneY in detourLanes(source: source, target: target, obstacles: obstacles, start: start, end: end, lane: lane, margin: margin) {
            candidates.append([
                start,
                RoutePoint(x: exitX, y: start.y),
                RoutePoint(x: exitX, y: laneY),
                RoutePoint(x: entryX, y: laneY),
                RoutePoint(x: entryX, y: end.y),
                end,
            ])
        }

        var best: [RoutePoint] = []
        var bestCost = (crossings: Int.max, length: Double.infinity)
        for candidate in candidates {
            let path = simplified(candidate)
            let cost = (
                crossings: crossings(of: path, source: source, target: target, obstacles: obstacles, clearance: margin / 2),
                length: length(of: path)
            )
            if cost.crossings < bestCost.crossings || (cost.crossings == bestCost.crossings && cost.length < bestCost.length - 0.5) {
                best = path
                bestCost = cost
            }
        }
        return best
    }

    /// Alturas possíveis da faixa horizontal de contorno, da mais provável para a menos.
    static func detourLanes(source: RouteRect, target: RouteRect, obstacles: [RouteRect], start: RoutePoint, end: RoutePoint, lane: Double, margin: Double) -> [Double] {
        var lanes: [Double] = []
        // Espaço livre entre os dois nós: passa no meio dele.
        if target.minY - source.maxY >= 2 * margin {
            lanes.append((source.maxY + target.minY) / 2 + lane)
        } else if source.minY - target.maxY >= 2 * margin {
            lanes.append((target.maxY + source.minY) / 2 + lane)
        }
        // Por fora dos dois nós, e por fora de todos os nós do Canvas.
        let pair = [source, target]
        let all = pair + obstacles
        for group in [pair, all] {
            let top = (group.map(\.minY).min() ?? source.minY) - margin
            let bottom = (group.map(\.maxY).max() ?? source.maxY) + margin
            let costTop = abs(start.y - top) + abs(end.y - top)
            let costBottom = abs(start.y - bottom) + abs(end.y - bottom)
            let ordered = costTop <= costBottom ? [top - abs(lane), bottom + abs(lane)] : [bottom + abs(lane), top - abs(lane)]
            lanes.append(contentsOf: ordered)
        }
        return lanes
    }

    /// Quantos nós o caminho atravessa. O miolo do nó de origem e do destino conta como
    /// o dos demais; o ponto de saída e o de entrada ficam na borda e não contam.
    /// Os demais ganham uma folga (`clearance`) para a linha não passar rente à borda.
    static func crossings(of path: [RoutePoint], source: RouteRect, target: RouteRect, obstacles: [RouteRect], clearance: Double = 14) -> Int {
        var blockers = [source, target]
        blockers += obstacles.map {
            RouteRect(x: $0.x - clearance, y: $0.y - clearance, width: $0.width + 2 * clearance, height: $0.height + 2 * clearance)
        }
        return blockers.filter { rect in
            zip(path, path.dropFirst()).contains { a, b in
                let lowX = min(a.x, b.x), highX = max(a.x, b.x), lowY = min(a.y, b.y), highY = max(a.y, b.y)
                return highX > rect.minX + 0.5 && lowX < rect.maxX - 0.5 && highY > rect.minY + 0.5 && lowY < rect.maxY - 0.5
            }
        }.count
    }

    /// Remove pontos repetidos e pontos no meio de um trecho reto.
    static func simplified(_ points: [RoutePoint]) -> [RoutePoint] {
        var out: [RoutePoint] = []
        for p in points {
            if let last = out.last, abs(last.x - p.x) < 0.01, abs(last.y - p.y) < 0.01 { continue }
            out.append(p)
        }
        var i = 1
        while i < out.count - 1 {
            let a = out[i - 1], b = out[i], c = out[i + 1]
            let sameX = abs(a.x - b.x) < 0.01 && abs(b.x - c.x) < 0.01
            let sameY = abs(a.y - b.y) < 0.01 && abs(b.y - c.y) < 0.01
            if sameX || sameY { out.remove(at: i) } else { i += 1 }
        }
        return out
    }

    /// Comprimento total do caminho.
    public static func length(of path: [RoutePoint]) -> Double {
        guard path.count > 1 else { return 0 }
        var total = 0.0
        for i in 1..<path.count {
            total += abs(path[i].x - path[i - 1].x) + abs(path[i].y - path[i - 1].y)
        }
        return total
    }

    /// Ponto a `distance` do início, andando pelo caminho (limitado ao início e ao fim).
    public static func point(on path: [RoutePoint], atDistance distance: Double) -> RoutePoint {
        guard let first = path.first else { return RoutePoint(x: 0, y: 0) }
        guard path.count > 1, distance > 0 else { return first }
        var remaining = distance
        for i in 1..<path.count {
            let a = path[i - 1], b = path[i]
            let seg = abs(b.x - a.x) + abs(b.y - a.y)
            if remaining <= seg, seg > 0 {
                let t = remaining / seg
                return RoutePoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
            }
            remaining -= seg
        }
        return path[path.count - 1]
    }

    /// Onde fica o rótulo da ligação: no meio do trecho central, que é o que
    /// mais varia de uma ligação para outra (o primeiro e o último trechos
    /// costumam ser compartilhados por ligações que saem do mesmo nó).
    public static func labelAnchor(of path: [RoutePoint]) -> RoutePoint {
        guard path.count > 1 else { return path.first ?? RoutePoint(x: 0, y: 0) }
        let segments = path.count - 1
        let i = segments / 2
        let a = path[i], b = path[i + 1]
        return RoutePoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
    }

    /// Posição do rótulo de cada ligação, sem um rótulo cobrir o outro: quando o lugar ideal
    /// já está ocupado, o rótulo desliza pelo mesmo trecho até achar espaço.
    public static func labelAnchors(for paths: [[RoutePoint]], badgeWidth: Double = 84, badgeHeight: Double = 20) -> [RoutePoint] {
        var placed: [RouteRect] = []
        var result: [RoutePoint] = []
        func box(_ c: RoutePoint) -> RouteRect {
            RouteRect(x: c.x - badgeWidth / 2, y: c.y - badgeHeight / 2, width: badgeWidth, height: badgeHeight)
        }
        func overlaps(_ a: RouteRect, _ b: RouteRect) -> Bool {
            a.minX < b.maxX && a.maxX > b.minX && a.minY < b.maxY && a.maxY > b.minY
        }
        for path in paths {
            let base = labelAnchor(of: path)
            var chosen = base
            if path.count > 1 {
                let i = (path.count - 1) / 2
                let a = path[i], b = path[i + 1]
                let horizontal = abs(a.y - b.y) < 0.01
                let half = (horizontal ? abs(b.x - a.x) : abs(b.y - a.y)) / 2 - 6
                let step = horizontal ? badgeWidth + 6 : badgeHeight + 4
                var offsets: [Double] = [0]
                var k = 1.0
                while k * step <= max(half, 0) {
                    offsets.append(k * step)
                    offsets.append(-k * step)
                    k += 1
                }
                for off in offsets {
                    let c = horizontal ? RoutePoint(x: base.x + off, y: base.y) : RoutePoint(x: base.x, y: base.y + off)
                    if !placed.contains(where: { overlaps($0, box(c)) }) {
                        chosen = c
                        break
                    }
                }
            }
            placed.append(box(chosen))
            result.append(chosen)
        }
        return result
    }

    /// Deslocamento lateral de cada ligação dentro de um grupo que liga o mesmo par de nós.
    public static func laneOffset(index: Int, count: Int, spacing: Double = 12) -> Double {
        guard count > 1 else { return 0 }
        return (Double(index) - Double(count - 1) / 2) * spacing
    }
}
