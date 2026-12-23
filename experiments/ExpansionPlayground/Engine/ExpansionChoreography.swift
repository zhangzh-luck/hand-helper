// Adapted from Telegram-iOS 4334a025cfdfcbf10ed5d98d5f07914797e7c19f.
// ExpansionGeometry and ExpansionChoreography, origin path. GPL-2.0-or-later.
import Foundation

struct ExpansionGeometry {
    let origin: CGRect
    let destination: CGRect
    let sourceRadius: CGFloat
    let targetRadius: CGFloat

    init?(origin: CGRect, destination: CGRect, sourceRadius: CGFloat, targetRadius: CGFloat) {
        for rect in [origin, destination] {
            guard !rect.isNull, !rect.isInfinite, rect.size.width > 0, rect.size.height > 0,
                  [rect.minX, rect.maxX, rect.minY, rect.maxY, rect.width, rect.height].allSatisfy(\.isFinite)
            else { return nil }
        }
        guard sourceRadius.isFinite, targetRadius.isFinite,
              (destination.minX - origin.minX).isFinite, (destination.maxX - origin.maxX).isFinite,
              (destination.minY - origin.minY).isFinite, (destination.maxY - origin.maxY).isFinite
        else { return nil }
        self.origin = origin
        self.destination = destination
        self.sourceRadius = min(max(0, sourceRadius), min(origin.width, origin.height) / 2)
        self.targetRadius = min(max(0, targetRadius), min(destination.width, destination.height) / 2)
    }
}

struct ExpansionFrame {
    let card: CGRect
    let radius: CGFloat
    let background: CGFloat
    let originContent: CGFloat
    let flight: CGFloat
    let flightAlpha: CGFloat
}

struct ExpansionChoreography {
    let geometry: ExpansionGeometry

    func frame(_ clock: ExpansionClock) -> ExpansionFrame {
        let start = geometry.origin
        let end = geometry.destination
        let fill = min(max(clock.time, 0), 1)
        let edge = ExpansionCurve.lead(fill)
        let minX = ExpansionCurve.mix(start.minX, end.minX, edge)
        let maxX = ExpansionCurve.mix(start.maxX, end.maxX, edge)
        // Only a downward-moving top can outrun the trailing bottom. Limit its
        // lead to (h0+h1)t(1-t), leaving at least h0(1-t)^2 + h1*t^2.
        let leadingY = ExpansionCurve.mix(start.minY, end.minY, edge)
        let linearY = ExpansionCurve.mix(start.minY, end.minY, fill)
        let minY = min(leadingY, linearY + (start.height + end.height) * fill * (1 - fill))
        let maxY = ExpansionCurve.mix(start.maxY, end.maxY, fill)
        let card: CGRect
        if fill == 0 { card = start }
        else if fill == 1 { card = end }
        else { card = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY) }
        let radius = ExpansionCurve.mix(geometry.sourceRadius, geometry.targetRadius, fill)
        return ExpansionFrame(
            card: card,
            radius: min(radius, min(card.width, card.height) * 0.5),
            background: clock.phase((0.05, 0.9), (0.1, 0.9)),
            originContent: 1 - ExpansionCurve.smooth(ExpansionCurve.ramp(fill, 0, 0.3)),
            flight: edge,
            flightAlpha: clock.phase((0.05, 0.6), (0.1, 0.6))
        )
    }
}
