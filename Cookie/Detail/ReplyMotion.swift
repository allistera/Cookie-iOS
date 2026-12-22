import SwiftUI

/// How the reply composer opens and closes. It grows from the bottom edge while
/// the keyboard lifts it, and settles without overshoot. Reduce Motion keeps
/// only a short fade.
struct ReplyMotion: Equatable {
    let reduceMotion: Bool

    /// The composer's size before it opens and after it closes.
    var closedScale: CGFloat { reduceMotion ? 1 : 0.92 }

    /// Closing is quicker than opening, so it never holds up reading.
    func animation(opening: Bool) -> Animation {
        if reduceMotion { return .easeOut(duration: 0.15) }
        return .smooth(duration: opening ? 0.36 : 0.28)
    }

    var composerTransition: AnyTransition {
        .scale(scale: closedScale, anchor: .bottom).combined(with: .opacity)
    }

    var glyphTransition: ContentTransition {
        reduceMotion ? .opacity : .symbolEffect(.replace)
    }
}
