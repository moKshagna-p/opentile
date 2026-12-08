import Foundation

public struct DrawingPoint: Codable, Equatable {
    public var x: Double
    public var y: Double
    public init(x: Double, y: Double) { self.x = x; self.y = y }
}
public struct WorkspaceSymbol: Codable {
    public let workspace: String
    public let strokes: [[DrawingPoint]]
    public init(workspace: String, strokes: [[DrawingPoint]]) {
        self.workspace = workspace; self.strokes = strokes
    }
}

/// Captures separate strokes without drawing connecting lines across finger lifts.
public struct DrawingCapture {
    public private(set) var strokes: [[DrawingPoint]] = []
    public private(set) var cancelled = false
    private var finger: Int?
    private var lastTime: Double?
    private var count = 0
    public init() {}
    public mutating func update(_ contacts: [Contact], time: Double) {
        guard !cancelled else { return }
        guard time.isFinite, lastTime.map({ time >= $0 }) ?? true,
              contacts.count <= 1, count < 4096,
              contacts.allSatisfy({ $0.point.x.isFinite && $0.point.y.isFinite && (0...1).contains($0.point.x) && (0...1).contains($0.point.y) }) else {
            cancelled = true; return
        }
        lastTime = time
        guard let contact = contacts.first else { finger = nil; return }
        if let finger, finger != contact.id { cancelled = true; return }
        if finger == nil { strokes.append([]) }
        finger = contact.id
        let point = DrawingPoint(x: contact.point.x, y: contact.point.y)
        if strokes[strokes.count - 1].last != point {
            strokes[strokes.count - 1].append(point); count += 1
        }
    }
}

public enum WorkspaceMatcher {
    private static func distance(_ a: DrawingPoint, _ b: DrawingPoint) -> Double {
        hypot(a.x - b.x, a.y - b.y)
    }
    static func normalized(_ strokes: [[DrawingPoint]]) -> [DrawingPoint]? {
        var count = 0
        var minX = Double.infinity, maxX = -Double.infinity
        var minY = Double.infinity, maxY = -Double.infinity
        for stroke in strokes {
            for point in stroke {
                guard point.x.isFinite, point.y.isFinite else { return nil }
                count += 1
                minX = min(minX, point.x); maxX = max(maxX, point.x)
                minY = min(minY, point.y); maxY = max(maxY, point.y)
            }
        }
        guard count >= 5 else { return nil }
        let scale = max(maxX - minX, maxY - minY)
        guard scale.isFinite, scale >= 0.06 else { return nil }
        var segments: [(stroke: Int, end: Int, length: Double)] = []
        segments.reserveCapacity(count)
        var total = 0.0
        for (index, stroke) in strokes.enumerated() where stroke.count > 1 {
            for i in 1..<stroke.count {
                let length = distance(stroke[i-1], stroke[i])
                if length > 0 {
                    segments.append((index, i, length))
                    total += length
                }
            }
        }
        guard total.isFinite, total >= 0.1 else { return nil }
        var result: [DrawingPoint] = []
        result.reserveCapacity(64)
        var index = 0, offset = 0.0
        for sample in 0..<64 {
            let target = total * (Double(sample) / 63)
            while index < segments.count - 1 && offset + segments[index].length < target {
                offset += segments[index].length; index += 1
            }
            let (stroke, end, length) = segments[index]
            let a = strokes[stroke][end - 1], b = strokes[stroke][end]
            let t = min(1, max(0, (target - offset) / length))
            result.append(.init(x: (a.x + (b.x-a.x)*t-minX)/scale,
                                y: (a.y + (b.y-a.y)*t-minY)/scale))
        }
        // Center the sampled ink rather than anchoring to an extreme point.
        // Normalize handwriting proportions, but limit expansion of narrow marks
        // so a slightly wobbly "1" does not become a full-width shape.
        let centerX = result.reduce(0) { $0 + $1.x } / Double(result.count)
        let centerY = result.reduce(0) { $0 + $1.y } / Double(result.count)
        let width = max((maxX - minX) / scale, 0.5)
        let height = max((maxY - minY) / scale, 0.5)
        for i in result.indices {
            result[i].x = (result[i].x - centerX) / width
            result[i].y = (result[i].y - centerY) / height
        }
        return result
    }
    public static func isValid(_ strokes: [[DrawingPoint]]) -> Bool { normalized(strokes) != nil }
    public static func match(_ strokes: [[DrawingPoint]], symbols: [WorkspaceSymbol]) -> String? {
        guard let input = normalized(strokes) else { return nil }
        func directed(_ a: [DrawingPoint], _ b: [DrawingPoint]) -> Double {
            a.reduce(0) { sum, point in
                // Squared distance preserves the nearest point for these normalized coordinates.
                var nearestSquared = Double.infinity
                for candidate in b {
                    let dx = point.x - candidate.x, dy = point.y - candidate.y
                    nearestSquared = min(nearestSquared, dx * dx + dy * dy)
                }
                return sum + nearestSquared.squareRoot()
            } / Double(a.count)
        }
        var scores: [String: Double] = [:]
        for symbol in symbols {
            guard let template = normalized(symbol.strokes) else { continue }
            let score = (directed(input, template) + directed(template, input)) / 2
            scores[symbol.workspace] = min(scores[symbol.workspace] ?? .infinity, score)
        }
        let ranked = scores.sorted { $0.value < $1.value }
        // Require a 25% lead over other workspaces; identical/near-tied
        // drawings remain ambiguous even when both scores are very small.
        guard let best = ranked.first, best.value < 0.09,
              ranked.count == 1 || best.value < ranked[1].value * 0.75 else { return nil }
        return best.key
    }
}
