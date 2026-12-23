import SwiftUI
import UIKit

/// The drawer's prints as they lie, and the part of them in view. Kept out of the view's own state: noting
/// where the drawer has been scrolled to redraws nothing.
@MainActor final class DrawerFloor {
    private(set) var spread = DrawerSpread(days: [], width: 0, pictureHeight: 0, labelHeight: 0)
    /// What can be seen between the labels above and below, measured on the wood the prints lie on.
    var viewport = CGRect.zero
    /// The print last gone to. Until somebody scrolls, it is the one that stays put when shapes are learned.
    var keeping: UUID?
    /// Where the top of the view has to be, now that newly learned shapes or a new width have moved the prints. Nil when
    /// nothing in view has moved.
    private(set) var rest: CGFloat?
    /// Corners of the wood and of the view a pinch is measured in, both on the screen.
    var woodCorner = CGPoint.zero, pinchCorner = CGPoint.zero

    private struct Dealt: Equatable { var width: CGFloat = 0, pictureHeight: CGFloat = 0 }
    private var dealt = Dealt()
    private var layout: DrawerLayout?
    private var revision = -1
    private var scale: CGFloat = 0
    private var days: [DrawerSpread.Day] = []

    /// Papers and shapes are looked up once for each change to the drawer. A pinch only deals them out again.
    func lay(_ layout: DrawerLayout, width: CGFloat, pictureHeight: CGFloat, scale: CGFloat, shapes: PrintShapes) -> DrawerSpread {
        let size = Dealt(width: width, pictureHeight: pictureHeight)
        let same = self.layout === layout && revision == shapes.revision && self.scale == scale
        if same, size == dealt { return spread }
        var still: (id: UUID, below: CGFloat)?
        // The cameras coming out, or the phone being turned, deals every row out again too.
        if revision != shapes.revision || width != dealt.width {
            rest = nil
            if self.layout === layout { still = anchor }
        }
        if !same {
            days = layout.days.map { day in
                DrawerSpread.Day(title: day.title, labelWidth: Self.labelWidth(day.title, scale: scale), pieces: day.records.map { record in
                    let paper = PrintCard.paperRoom(record)
                    return DrawerSpread.Piece(id: record.id, aspect: shapes.aspect(of: record), sides: paper.sides, margins: paper.margins)
                })
            }
            self.layout = layout
            self.revision = shapes.revision
            self.scale = scale
        }
        dealt = size
        spread = DrawerSpread(days: days, width: width, pictureHeight: pictureHeight, labelHeight: Self.labelHeight(scale: scale))
        if let still { settle(on: still) }
        return spread
    }

    /// A print in view and how far below the top of the view it lies: the one last gone to, or the topmost.
    private var anchor: (id: UUID, below: CGFloat)? {
        if let keeping, inView(keeping), let frame = frame(of: keeping) { return (keeping, frame.minY - viewport.minY) }
        // At the top of the drawer, the top is what should stay.
        guard viewport.minY > 1 else { return nil }
        let shown = spread.prints(in: spread.rows(from: viewport.minY, to: viewport.maxY))
        guard let top = shown.first(where: { spread.frames[$0].minY >= viewport.minY - 1 }) ?? shown.first else { return nil }
        return (spread.ids[top], spread.frames[top].minY - viewport.minY)
    }

    /// Works out where the view must be for that print to lie where it did.
    private func settle(on anchor: (id: UUID, below: CGFloat)) {
        guard let frame = frame(of: anchor.id) else { return }
        let top = max(0, frame.minY - anchor.below)
        guard abs(top - viewport.minY) > 0.5 else { return }
        rest = top
        // More may be learned before the drawer has moved.
        viewport.origin.y = top
    }

    /// Something above the prints has come or gone. False at the top, where it is meant to be seen.
    func stay() -> Bool {
        guard viewport.minY > 1 else { return false }
        rest = viewport.minY
        return true
    }

    /// Where on the wood fingers came down.
    func place(ofPinch start: CGPoint) -> CGPoint {
        CGPoint(x: start.x + pinchCorner.x - woodCorner.x, y: start.y + pinchCorner.y - woodCorner.y)
    }

    func frame(of id: UUID) -> CGRect? {
        guard let position = layout?.positions[id], spread.frames.indices.contains(position) else { return nil }
        return spread.frames[position]
    }

    /// Whether enough of a print shows for somebody to have found it.
    func inView(_ id: UUID) -> Bool {
        guard let frame = frame(of: id), viewport.height > 0 else { return false }
        return Self.shows(frame, in: viewport)
    }

    static func shows(_ frame: CGRect, in viewport: CGRect) -> Bool {
        let seen = min(frame.maxY, viewport.maxY) - max(frame.minY, viewport.minY)
        return seen >= min(frame.height, viewport.height) * 0.6
    }

    /// A print held is lifted, so it takes a little more than its own place.
    static func lifted(_ frame: CGRect) -> CGRect {
        let room = frame.height * 0.04 + 8
        return CGRect(x: frame.minX, y: max(0, frame.minY - room), width: frame.width, height: frame.maxY + room - max(0, frame.minY - room))
    }

    /// Whether all of a held print shows clear of the tray. One too tall for that need only mostly show.
    static func showsWhole(_ frame: CGRect, in viewport: CGRect) -> Bool {
        let lifted = lifted(frame)
        guard lifted.height <= viewport.height else { return shows(frame, in: viewport) }
        return lifted.minY >= viewport.minY - 1 && lifted.maxY <= viewport.maxY + 1
    }

    /// Those lying in view now.
    var idsInView: Set<UUID> {
        Set(spread.prints(in: spread.rows(from: viewport.minY, to: viewport.maxY)).map { spread.ids[$0] })
    }

    /// The dates are label tape 12 points high, growing with the text size up to the first of the largest sizes.
    static let labelSize: CGFloat = 12, largestScale: CGFloat = 1.65

    static func labelHeight(scale: CGFloat) -> CGFloat { max(40, labelSize * scale * 1.4 + 24) }

    static func labelWidth(_ title: String, scale: CGFloat) -> CGFloat {
        let font = UIFont(name: "AvenirNextCondensed-Heavy", size: labelSize * scale) ?? .systemFont(ofSize: labelSize * scale, weight: .heavy)
        let words = (title as NSString).size(withAttributes: [.font: font, .kern: labelSize * 0.15])
        return ceil(words.width + labelSize * 1.4)
    }
}
