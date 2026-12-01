import Foundation

public struct SpeakerActivity: Sendable {
    public let localID: Int
    public let start: TimeInterval
    public let end: TimeInterval
    public let embedding: [Float]?
    public init(localID: Int, start: TimeInterval, end: TimeInterval, embedding: [Float]? = nil) {
        self.localID = localID; self.start = start; self.end = end; self.embedding = embedding
    }
}

public protocol SpeakerAnalyzing: Sendable {
    var modelID: String { get async }
    func prepare() async throws
    func analyze(_ samples: [Float]) async throws -> [SpeakerActivity]
}

/// Links model-local clusters within one recording; identities remain unconfirmed.
struct MeetingSpeakerTracker: Sendable {
    private var centroids: [(SpeakerIdentity, [Float])] = []

    mutating func identify(_ activities: [SpeakerActivity]) -> [Int: SpeakerIdentity] {
        var assigned: [Int: SpeakerIdentity] = [:]
        var used = Set<String>()
        for activity in activities.sorted(by: { $0.start < $1.start }) where assigned[activity.localID] == nil {
            guard let raw = activity.embedding, let embedding = Self.normalized(raw) else {
                assigned[activity.localID] = .unknown
                continue
            }
            let matches = centroids.filter { !used.contains($0.0.id) && $0.1.count == embedding.count }.map { item in
                (item.0, zip(item.1, embedding).reduce(Float(0)) { $0 + $1.0 * $1.1 })
            }.sorted { $0.1 > $1.1 }
            let identity: SpeakerIdentity
            // Conservative starting policy, to be calibrated on the actual model/audio.
            if let best = matches.first, best.1 >= 0.85, matches.count == 1 || best.1 - matches[1].1 >= 0.08 {
                identity = best.0
            } else {
                identity = SpeakerIdentity(id: "speaker-\(centroids.count + 1)", name: "说话人 \(centroids.count + 1)")
                centroids.append((identity, embedding))
            }
            used.insert(identity.id)
            assigned[activity.localID] = identity
        }
        return assigned
    }

    static func normalized(_ vector: [Float]) -> [Float]? {
        guard !vector.isEmpty, vector.allSatisfy(\.isFinite) else { return nil }
        let magnitude = sqrt(vector.reduce(Double(0)) { $0 + Double($1) * Double($1) })
        guard magnitude.isFinite, magnitude > 0 else { return nil }
        return vector.map { Float(Double($0) / magnitude) }
    }
}
