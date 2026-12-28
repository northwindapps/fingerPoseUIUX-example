import SwiftUI

enum Card: String, CaseIterable, Identifiable {
    case rock = "✊", paper = "✋", scissors = "✌️"
    var id: Self { self }
}

/// Card positions and the card being dragged. Positions are 0...1 of the screen, so they survive rotation.
struct CardBoard {
    static let cardSize: CGFloat = 120

    private(set) var positions: [Card: CGPoint] = [.rock: CGPoint(x: 0.25, y: 0.65),
                                                   .paper: CGPoint(x: 0.5, y: 0.65),
                                                   .scissors: CGPoint(x: 0.75, y: 0.65)]
    private(set) var grabbed: Card?
    private var grabOffset = CGSize.zero

    func center(_ card: Card, in screen: CGSize) -> CGPoint {
        let p = positions[card] ?? CGPoint(x: 0.5, y: 0.5)
        return CGPoint(x: p.x * screen.width, y: p.y * screen.height)
    }

    func card(at point: CGPoint, in screen: CGSize) -> Card? {
        let size = Self.cardSize
        let frames = Dictionary(uniqueKeysWithValues: Card.allCases.map { card -> (Card, CGRect) in
            let c = center(card, in: screen)
            return (card, CGRect(x: c.x - size / 2, y: c.y - size / 2, width: size, height: size))
        })
        return AirTarget.hit(point, in: frames)
    }

    mutating func grab(at point: CGPoint, in screen: CGSize) {
        guard let card = card(at: point, in: screen) else { return }
        let c = center(card, in: screen)
        grabbed = card
        grabOffset = CGSize(width: c.x - point.x, height: c.y - point.y)
    }

    mutating func drag(to point: CGPoint, in screen: CGSize) {
        guard let grabbed else { return }
        place(grabbed, at: CGPoint(x: point.x + grabOffset.width, y: point.y + grabOffset.height), in: screen)
    }

    mutating func drop() { grabbed = nil }

    /// Moves a card, keeping all of it on screen.
    mutating func place(_ card: Card, at point: CGPoint, in screen: CGSize) {
        let half = Self.cardSize / 2
        guard screen.width > half * 2, screen.height > half * 2 else { return }
        positions[card] = CGPoint(x: min(max(point.x, half), screen.width - half) / screen.width,
                                  y: min(max(point.y, half), screen.height - half) / screen.height)
    }
}

struct CardsView: View {
    @Binding var board: CardBoard
    let hovered: Card?
    let screen: CGSize

    var body: some View {
        ForEach(Card.allCases) { card in
            let held = board.grabbed == card
            Text(card.rawValue)
                .font(.system(size: 64))
                .frame(width: CardBoard.cardSize, height: CardBoard.cardSize)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 24))
                .overlay {
                    RoundedRectangle(cornerRadius: 24)
                        .strokeBorder(held ? .green : .yellow, lineWidth: held || hovered == card ? 5 : 0)
                }
                .scaleEffect(held ? 1.1 : 1)
                .animation(.easeOut(duration: 0.12), value: held)
                .position(board.center(card, in: screen))
                .zIndex(held ? 1 : 0)
                .gesture(DragGesture(coordinateSpace: .global).onChanged {
                    board.place(card, at: $0.location, in: screen)
                })
        }
    }
}
