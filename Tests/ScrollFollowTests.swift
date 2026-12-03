import CoreGraphics

extension ChatJournalTests {
    static func scrollFollow() throws {
        func metrics(content: CGFloat, viewport: CGFloat = 400, offset: CGFloat) -> ScrollFollow.Metrics {
            ScrollFollow.Metrics(contentHeight: content, viewportHeight: viewport, distanceFromTop: offset,
                                 distanceFromBottom: content - viewport - offset)
        }

        var follow = ScrollFollow()
        try require(follow.isFollowing && follow.metrics == nil, "A new transcript follows the latest content")
        try require(follow.observe(metrics(content: 1000, offset: 0), isUserScrolling: false),
                    "The first layout away from the bottom scrolls to the latest content")
        try require(!follow.observe(metrics(content: 1000, offset: 600), isUserScrolling: false) && follow.isFollowing,
                    "Reaching the bottom keeps following without another scroll")
        try require(follow.observe(metrics(content: 1300, offset: 600), isUserScrolling: false),
                    "Streamed or appended content scrolls the view while following")
        try require(follow.observe(metrics(content: 1300, viewport: 300, offset: 1000), isUserScrolling: false) == false,
                    "A viewport resize that keeps the bottom visible needs no scroll")
        try require(follow.observe(metrics(content: 1300, viewport: 350, offset: 930), isUserScrolling: false) == false && follow.isFollowing,
                    "Small differences within the tolerance count as the bottom")

        func ids(_ range: ClosedRange<Int>) -> [String] { range.map { "message-\($0)" } }

        var reader = ScrollFollow()
        _ = reader.observe(metrics(content: 1000, offset: 600), isUserScrolling: false)
        try require(!reader.observe(metrics(content: 1000, offset: 300), isUserScrolling: true, itemIDs: ids(1...5)) && !reader.isFollowing,
                    "Scrolling up pauses following")
        try require(!reader.observe(metrics(content: 1600, offset: 300), isUserScrolling: false, itemIDs: ids(1...7)),
                    "New content never pulls a paused reader down")
        try require(reader.unseenCount(of: ids(1...7)) == 2, "The pill counts items added since following paused")
        try require(reader.unseenCount(of: ids(4...9)) == 4, "Trimming the oldest messages keeps counting the new ones")
        try require(reader.unseenCount(of: ids(150...420)) == 271, "A long session whose history was capped still counts every new message")
        try require(reader.unseenCount(of: ids(1...3) + ids(6...8)) == 3, "An answered approval leaving the list does not lower the count")
        try require(!reader.observe(metrics(content: 1600, offset: 1190), isUserScrolling: true, itemIDs: ids(1...7)) && reader.isFollowing,
                    "Returning to the bottom resumes following")
        try require(reader.unseenCount(of: ids(1...7)) == 0, "Resuming clears the unseen count")

        var wheel = ScrollFollow()
        _ = wheel.observe(metrics(content: 1000, offset: 600), isUserScrolling: false)
        _ = wheel.observe(metrics(content: 1000, offset: 560), isUserScrolling: false, itemIDs: ids(1...3))
        try require(!wheel.isFollowing, "Moving up without a layout change pauses even without a reported scroll phase")
        wheel.resume()
        try require(wheel.isFollowing && wheel.unseenCount(of: ids(1...9)) == 0, "Jumping to the latest content resumes following")

        var streaming = ScrollFollow()
        _ = streaming.observe(metrics(content: 1000, offset: 600), isUserScrolling: false)
        try require(!streaming.observe(metrics(content: 1300, offset: 550), isUserScrolling: false, itemIDs: ids(1...4)) && !streaming.isFollowing,
                    "Scrolling up while content streams pauses even without a reported scroll phase")

        var composer = ScrollFollow()
        _ = composer.observe(metrics(content: 1000, offset: 600), isUserScrolling: false)
        try require(composer.observe(metrics(content: 1000, viewport: 340, offset: 600), isUserScrolling: false) && composer.isFollowing,
                    "A taller composer shrinking the viewport keeps following")

        var block = ScrollFollow()
        _ = block.observe(metrics(content: 40, viewport: 40, offset: 0), isUserScrolling: false)
        try require(block.isFollowing && !(block.metrics?.isOverflowing ?? true), "A short thinking block does not overflow")
        try require(block.observe(metrics(content: 120, viewport: 80, offset: 0), isUserScrolling: false),
                    "A thinking block that outgrows its cap scrolls to its latest lines")
        try require(block.metrics?.isOverflowing == true && block.metrics?.isAtTop == true, "The block reports overflow and its top edge")
        print("PASS transcript and thinking block stick to the bottom, pause on user scroll and count unseen items")
    }
}
