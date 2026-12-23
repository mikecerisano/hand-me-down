import CoreGraphics
import Foundation

/// Where every print lies in the drawer. Rows are dealt from edge to edge, so that a day with four pictures
/// fills the wood as a day with five does. A day starts a row of its own, unless the day before it had only
/// one or two prints: then the two share, each under its own date.
///
/// Worked out for the whole drawer at once, from the prints' shapes alone. So any print can be found and
/// gone to without having been drawn, and a pinch moves each one from where it was to where it will be.
struct DrawerSpread {
    /// What the layout needs to know about one print.
    struct Piece: Equatable {
        let id: UUID
        /// Width over height of the picture itself.
        let aspect: CGFloat
        /// Paper to the left and right of the picture, together.
        let sides: CGFloat
        /// Paper above and below it, together.
        let margins: CGFloat
    }

    struct Day {
        let title: String
        let labelWidth: CGFloat
        let pieces: [Piece]
    }

    struct Heading: Equatable {
        let day: Int
        let row: Int
        let title: String
        let x: CGFloat
        let y: CGFloat
    }

    struct Row: Equatable {
        /// Positions in the drawer's order.
        let prints: Range<Int>
        let top: CGFloat
        let bottom: CGFloat
    }

    /// A day this short lets the next one start beside it.
    static let sparse = 2
    /// How much a row may grow to reach the far edge. One that would still fall short grows only a little.
    static let stretch: CGFloat = 1.35, shortStretch: CGFloat = 1.12
    static let gap: CGFloat = 9, dayGap: CGFloat = 20, rowGap: CGFloat = 16

    private(set) var ids: [UUID] = []
    private(set) var frames: [CGRect] = []
    private(set) var rows: [Row] = []
    private(set) var headings: [Heading] = []
    private(set) var height: CGFloat = 0

    /// `pictureHeight` is how tall a picture would be if nothing had to fit. `labelHeight` is the strip of
    /// wood kept clear for the dates above a row in which a day begins.
    init(days: [Day], width: CGFloat, pictureHeight: CGFloat, labelHeight: CGFloat) {
        guard width > 0, pictureHeight > 0 else { return }
        var row: [Placed] = [], natural: CGFloat = 0, top: CGFloat = 0
        func close() {
            guard !row.isEmpty else { return }
            deal(row, days: days, width: width, pictureHeight: pictureHeight, labelHeight: labelHeight, top: &top)
            row = []
            natural = 0
        }
        for (number, day) in days.enumerated() {
            if number == 0 || days[number - 1].pieces.count > Self.sparse { close() }
            for (index, piece) in day.pieces.enumerated() {
                let paper = piece.aspect * pictureHeight + piece.sides
                let space = row.isEmpty ? 0 : index == 0 ? Self.dayGap : Self.gap
                // A print may hang a little over the edge: the whole row is then drawn in to fit.
                var needs = natural + space + paper * 0.55
                if index == 0, !row.isEmpty {
                    let labels = row.compactMap { $0.starts ? days[$0.day].labelWidth + Self.gap : nil }.reduce(0, +)
                    needs = max(needs, labels + day.labelWidth)
                }
                if !row.isEmpty, needs > width { close() }
                natural += (row.isEmpty ? 0 : space) + paper
                row.append(Placed(piece: piece, day: number, starts: index == 0))
            }
        }
        close()
        height = max(0, top - Self.rowGap)
    }

    private struct Placed {
        let piece: Piece
        let day: Int
        let starts: Bool
    }

    private mutating func deal(_ row: [Placed], days: [Day], width: CGFloat, pictureHeight: CGFloat, labelHeight: CGFloat, top: inout CGFloat) {
        let pictures = row.reduce(CGFloat(0)) { $0 + $1.piece.aspect } * pictureHeight
        let paper = row.reduce(CGFloat(0)) { $0 + $1.piece.sides }
        var gaps = row.indices.map { $0 == 0 ? CGFloat(0) : row[$0].starts ? Self.dayGap : Self.gap }
        func scale() -> CGFloat {
            let fit = (width - paper - gaps.reduce(0, +)) / max(1, pictures)
            return max(0.1, fit > Self.stretch ? Self.shortStretch : fit)
        }
        var grow = scale()
        // A date can be wider than the one small print under it. The next day stands clear of it.
        let starts = row.indices.filter { row[$0].starts }
        if starts.count > 1 {
            for _ in 0..<4 {
                for (one, next) in zip(starts, starts.dropFirst()) {
                    var taken = (one..<next).reduce(CGFloat(0)) { $0 + row[$1].piece.aspect * pictureHeight * grow + row[$1].piece.sides }
                    taken += ((one + 1)..<max(next, one + 1)).reduce(CGFloat(0)) { $0 + gaps[$1] }
                    gaps[next] = max(Self.dayGap, days[row[one].day].labelWidth + Self.gap - taken)
                }
                grow = scale()
            }
        }
        let picture = pictureHeight * grow
        let tallest = row.map { picture + $0.piece.margins }.max() ?? 0
        let first = frames.count, strip = starts.isEmpty ? 0 : labelHeight
        var x: CGFloat = 0
        var dates: [(day: Int, x: CGFloat)] = []
        for (index, placed) in row.enumerated() {
            x += gaps[index]
            let size = CGSize(width: placed.piece.aspect * picture + placed.piece.sides, height: picture + placed.piece.margins)
            if placed.starts { dates.append((placed.day, x)) }
            ids.append(placed.piece.id)
            frames.append(CGRect(x: x, y: top + strip + (tallest - size.height) / 2, width: size.width, height: size.height))
            x += size.width
        }
        // Each date is over its day's first print, or a little to the left where it would run off the edge.
        var edge = width
        for index in dates.indices.reversed() {
            dates[index].x = max(0, min(dates[index].x, edge - days[dates[index].day].labelWidth))
            edge = dates[index].x - Self.gap
        }
        headings += dates.map { Heading(day: $0.day, row: rows.count, title: days[$0.day].title, x: $0.x, y: top) }
        let bottom = top + strip + tallest
        rows.append(Row(prints: first..<frames.count, top: top, bottom: bottom))
        top = bottom + Self.rowGap
    }

    /// The rows that touch this stretch of the drawer.
    func rows(from upper: CGFloat, to lower: CGFloat) -> Range<Int> {
        let first = firstRow { $0.bottom >= upper }
        let end = firstRow { $0.top > lower }
        return first..<max(first, end)
    }

    func prints(in rows: Range<Int>) -> Range<Int> {
        guard let first = rows.first, let last = rows.last else { return 0..<0 }
        return self.rows[first].prints.lowerBound..<self.rows[last].prints.upperBound
    }

    /// The print under a finger, or the nearest to it. Prints overlap a little, and a sweep crosses the gaps.
    func print(at point: CGPoint) -> Int? {
        guard !rows.isEmpty else { return nil }
        let row = min(firstRow { $0.bottom >= point.y }, rows.count - 1)
        var best: (index: Int, distance: CGFloat)?
        for index in prints(in: max(0, row - 1)..<min(rows.count, row + 2)) {
            let frame = frames[index]
            let away = hypot(max(frame.minX - point.x, 0, point.x - frame.maxX), max(frame.minY - point.y, 0, point.y - frame.maxY))
            if away < (best?.distance ?? .infinity) { best = (index, away) }
        }
        return best?.index
    }

    private func firstRow(where matches: (Row) -> Bool) -> Int {
        var low = 0, high = rows.count
        while low < high {
            let middle = (low + high) / 2
            if matches(rows[middle]) { high = middle } else { low = middle + 1 }
        }
        return low
    }
}

/// Which cameras' prints are out, and how many each compartment would leave lying there.
struct DrawerSifting: Equatable {
    let all: Int
    let starred: Int
    let cameras: [String: Int]

    /// STARRED and a camera work together, so each is counted with the other as it stands.
    init(records: [PhotoRecord], camera: String?, starredOnly: Bool) {
        all = records.count
        starred = records.count { $0.starred == true && (camera == nil || $0.cameraID == camera) }
        var counts: [String: Int] = [:]
        for record in records where !starredOnly || record.starred == true { counts[record.cameraID, default: 0] += 1 }
        cameras = counts
    }
}

/// Picking a day, or everything lying out, in one press.
enum DrawerPicks {
    static func has(_ ids: [UUID], in picked: Set<UUID>) -> Bool { !ids.isEmpty && ids.allSatisfy(picked.contains) }

    /// All of them, or none of them if they were all picked already. The rest of what is picked stays.
    static func toggling(_ ids: [UUID], in picked: Set<UUID>) -> Set<UUID> {
        has(ids, in: picked) ? picked.subtracting(ids) : picked.union(ids)
    }
}

/// How the drawer divides its room between the cameras' compartment and the prints.
enum DrawerRoom {
    /// The cameras stand down the side where there is width for it, and lie along the top where there is not.
    static func besides(width: CGFloat) -> Bool { width >= 600 }
    static let side: CGFloat = 112, along: CGFloat = 78

    /// Put away, the compartment is only a strip. On a Duo it still covers the camera hole, so the title stays clear of it.
    static func side(tucked: Bool, hinge: Bool) -> CGFloat { tucked ? (hinge ? 64 : 52) : side }

    /// How far down the compartment its contents start, so the phone's camera hole falls on bare wood.
    /// `assumed` is for a Duo that cannot say where its hole is: near the top left.
    static func clearance(hole: CGRect?, assumed: Bool, width: CGFloat = side) -> CGFloat {
        guard let hole else { return assumed ? 104 : 12 }
        // Held another way up, the hole is somewhere else, or wholly in the margin beside the compartment.
        guard hole.minX < width, hole.maxX > 0, hole.minY < 160 else { return 12 }
        return max(12, hole.maxY + 10)
    }

    /// How far up from the bottom of the compartment its contents stop, when the hole is down there.
    static func rise(hole: CGRect?, height: CGFloat, width: CGFloat = side) -> CGFloat {
        guard let hole, hole.minX < width, hole.maxX > 0, hole.minY >= 160, hole.minY < height, hole.maxY > height - 120 else { return 0 }
        return height - hole.minY + 10
    }

    /// Room to leave at each end of the tray or the labels along the front, when the phone is held so that
    /// its camera hole falls there.
    static func ends(hole: CGRect?, room: CGSize) -> (leading: CGFloat, trailing: CGFloat) {
        guard let hole, hole.minY < room.height, hole.maxY > room.height - 130 else { return (0, 0) }
        return hole.midX < room.width / 2 ? (max(0, hole.maxX + 10), 0) : (0, max(0, room.width - hole.minX + 10))
    }

    /// How tall a picture is at the size the prints were last pinched to, which was kept as a width.
    static func pictureHeight(printWidth: CGFloat) -> CGFloat { printWidth * 0.75 }
}
