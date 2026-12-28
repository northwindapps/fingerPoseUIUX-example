import Foundation

/// The shapes the app reacts to. Scissors and peace are the same hand shape,
/// so they share one case and only the displayed name differs.
enum HandGesture: String {
    case paper, rock, scissors, thumbsUp, pointing

    /// Maps a MediaPipe label to a gesture. Other labels ("None", "ILoveYou", ...) are ignored.
    init?(label: String, score: Float, minimumScore: Float = 0.5) {
        guard score >= minimumScore else { return nil }
        switch label {
        case "Open_Palm": self = .paper
        case "Closed_Fist": self = .rock
        case "Victory": self = .scissors
        case "Thumb_Up": self = .thumbsUp
        case "Pointing_Up": self = .pointing
        default: return nil
        }
    }

    func title(gameMode: Bool) -> String {
        switch self {
        case .paper: return "Paper"
        case .rock: return "Rock"
        case .scissors: return gameMode ? "Scissors" : "Peace"
        case .thumbsUp: return "Thumbs up"
        case .pointing: return "Pointing"
        }
    }

    var emoji: String {
        switch self {
        case .paper: return "✋"
        case .rock: return "✊"
        case .scissors: return "✌️"
        case .thumbsUp: return "👍"
        case .pointing: return "☝️"
        }
    }
}

/// Changes its value only after the same reading has repeated for `requiredFrames` frames.
struct GestureStabilizer {
    let requiredFrames: Int
    private(set) var current: HandGesture?
    private var candidate: HandGesture?
    private var count = 0

    init(requiredFrames: Int = 5) { self.requiredFrames = requiredFrames }

    mutating func update(_ reading: HandGesture?) -> HandGesture? {
        if reading == candidate {
            count += 1
        } else {
            candidate = reading
            count = 1
        }
        if count >= requiredFrames { current = candidate }
        return current
    }

    mutating func reset() { self = GestureStabilizer(requiredFrames: requiredFrames) }
}
