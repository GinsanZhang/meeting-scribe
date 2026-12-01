import Testing
import MeetingScribeCore

@Test func anEvidenceExcerptHighlightsTheExactSupportingClauseWithContext() {
    let excerpt = EvidenceExcerpt.make(
        source: "验收日期是十二月四日，发布日期是十二月七日。",
        focus: "发布日期是十二月七日"
    )

    #expect(excerpt.isExactMatch)
    #expect(excerpt.match == "发布日期是十二月七日")
    #expect(excerpt.fullText == "验收日期是十二月四日，发布日期是十二月七日。")
}

@Test func anEvidenceExcerptFallsBackToTheFullSourceWhenThereIsNoVerbatimMatch() {
    let excerpt = EvidenceExcerpt.make(
        source: "需要客户书面确认后再发布。",
        focus: "待客户确认后再安排上线"
    )

    #expect(!excerpt.isExactMatch)
    #expect(excerpt.match == "需要客户书面确认后再发布。")
    #expect(excerpt.fullText == "需要客户书面确认后再发布。")
}
