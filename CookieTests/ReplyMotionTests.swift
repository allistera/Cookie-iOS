import SwiftUI
import Testing

@testable import Cookie

struct ReplyMotionTests {
    @Test func reduceMotionFadesWithoutScaling() {
        let motion = ReplyMotion(reduceMotion: true)
        #expect(motion.closedScale == 1)
        #expect(motion.glyphTransition == .opacity)
        #expect(motion.animation(opening: true) == .easeOut(duration: 0.15))
        #expect(motion.animation(opening: false) == .easeOut(duration: 0.15))
    }

    @Test func fullMotionSettlesWithoutBounceAndClosesFaster() {
        let motion = ReplyMotion(reduceMotion: false)
        #expect(motion.closedScale == 0.92)
        #expect(motion.animation(opening: true) == .smooth(duration: 0.36))
        #expect(motion.animation(opening: false) == .smooth(duration: 0.28))
    }
}
