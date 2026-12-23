import Jynx

// Layout in one dimension. Widths and heights are settled separately, with the same tools.

/// How an element takes up slack: space beyond its preferred length.
public struct Stretch: Hashable, Sendable {
    /// Degree of elasticity. Zero is non-stretchy.
    /// The highest rank among siblings takes all the slack.
    public let rank: Int
    /// How many shares of the slack this element takes, among siblings of the same rank.
    /// Zero is also non-stretchy.
    public let count: Int

    public init(rank: Int = 1, count: Int = 1) {
        self.rank = max(0, rank)
        self.count = max(0, count)
    }

    public static let fixed = Stretch(rank: 0, count: 0)

    public var isFixed: Bool { rank == 0 || count == 0 }
}

/// What an element asks for in one dimension.
public struct Extent: Hashable, Sendable {
    /// Below this the content doesn't fit.
    public var min: Double
    /// What it takes when there is enough space.
    public var preferred: Double
    /// Whether it takes more than that.
    public var stretch: Stretch

    /// `preferred` is `min` unless given.
    public init(min: Double, preferred: Double? = nil, stretch: Stretch = .fixed) {
        self.min = min
        self.preferred = Swift.max(min, preferred ?? min)
        self.stretch = stretch
    }

    /// The same, with `amount` more space around it.
    public func grown(by amount: Double) -> Extent {
        Extent(min: min + amount, preferred: preferred + amount, stretch: stretch)
    }
}

/// Where an element was put in one dimension, from its parent's start.
public struct Segment: Hashable, Sendable {
    public var start: Double
    public var length: Double

    public init(start: Double, length: Double) {
        self.start = start
        self.length = length
    }
}

/// Stacking: elements one after another.
extension Array where Element == Extent {
    /// What a stack of these needs along its axis.
    public func stacked(gap: Double) -> Extent {
        let gaps = totalGap(gap)
        return Extent(min: map(\.min).reduce(gaps, +), preferred: map(\.preferred).reduce(gaps, +), stretch: sharedStretch)
    }

    /// Divides `length` among them, in order.
    /// - Room for every preferred length: the stretchy ones share the slack.
    /// - Less than that: each gives up the same fraction of the way down to its minimum.
    /// - Less than the minimums: they get their minimums, and run past the end.
    public func divide(_ length: Double, gap: Double) -> [Segment] {
        let needs = stacked(gap: gap)
        let lengths: [Double]
        if length >= needs.preferred {
            let shares = map { !$0.stretch.isFixed && $0.stretch.rank == needs.stretch.rank ? Double($0.stretch.count) : 0 }
            let total = shares.reduce(0, +)
            let slack = length - needs.preferred
            lengths = zip(self, shares).map { $0.preferred + (total > 0 ? slack * $1 / total : 0) }
        } else {
            let fraction = Swift.max(0, length - needs.min) / (needs.preferred - needs.min)
            lengths = map { $0.preferred > $0.min ? $0.min + ($0.preferred - $0.min) * fraction : $0.min }
        }
        var start = 0.0
        return lengths.map { length in
            defer { start += length + gap }
            return Segment(start: start, length: length)
        }
    }

    private func totalGap(_ gap: Double) -> Double { gap * Double(Swift.max(0, count - 1)) }
}

/// Side by side: elements that share the same length (across a stack, for example).
extension Array where Element == Extent {
    /// What is needed to hold every one of them.
    public var overlaid: Extent {
        Extent(min: map(\.min).max() ?? 0, preferred: map(\.preferred).max() ?? 0, stretch: sharedStretch)
    }

    /// Puts each one in `length` on its own: stretchy ones fill it, others get what they
    /// prefer (if there is room) and are aligned.
    public func align(in length: Double, _ alignment: Alignment) -> [Segment] {
        map { extent in
            let fills = alignment == .stretch || !extent.stretch.isFixed
            let own = Swift.max(extent.min, fills ? length : Swift.min(extent.preferred, length))
            let start = switch alignment {
            case .start, .stretch: 0.0
            case .center: (length - own) / 2
            case .end: length - own
            }
            return Segment(start: Swift.max(0, start), length: own)
        }
    }

    /// A group is as stretchy as its stretchiest member, and counts as one share.
    private var sharedStretch: Stretch {
        let rank = map(\.stretch).filter { !$0.isFixed }.map(\.rank).max()
        return rank.map { Stretch(rank: $0, count: 1) } ?? .fixed
    }
}
