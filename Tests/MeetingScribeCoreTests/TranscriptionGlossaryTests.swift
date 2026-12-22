import Foundation
import Testing
import MeetingScribeCore

@Test func aKnownNameRestoresHanyuPinyinHomophonesInTranscript() {
    let glossary = TranscriptionGlossary(entries: ["夏总"])
    let recognized = "他他只要下总同意就行。对啊，他只要下总能同意的话，他的单就能过去啊。"
    #expect(glossary.correcting(recognized) == "他他只要夏总同意就行。对啊，他只要夏总能同意的话，他的单就能过去啊。")
}

@Test func explicitAliasesRepairNonHomophoneConfusions() {
    let glossary = TranscriptionGlossary(entries: ["夏总=下属,下总"])
    #expect(glossary.correcting("只要下属同意就行。") == "只要夏总同意就行。")
    #expect(glossary.correcting("只要下总同意就行。") == "只要夏总同意就行。")
}

@Test func glossaryCorrectionLeavesUnrelatedWordsNumbersAndOtherNamesAlone() {
    let glossary = TranscriptionGlossary(entries: ["夏总"])
    let text = "今天下单 3 次，张总同意了吗？"
    #expect(glossary.correcting(text) == text)
    #expect(glossary.isEmpty == false)
    #expect(TranscriptionGlossary.empty.correcting(text) == text)
}

@Test func conflictingTermHomophonesAreNotGuessed() {
    let glossary = TranscriptionGlossary(entries: ["夏总", "下总"])
    #expect(glossary.correcting("下总同意就行") == "下总同意就行")
    #expect(glossary.correcting("夏总同意就行") == "夏总同意就行")
}

@Test func glossaryEntriesSupportLinesSemicolonsAndAliasLists() {
    let entries = TranscriptionGlossary.entries(from: "夏总\n张工；李经理=李经历,李经里; 王总")
    #expect(entries == ["夏总", "张工", "李经理=李经历,李经里", "王总"])
    let glossary = TranscriptionGlossary(entries: entries)
    #expect(glossary.correcting("李经历说下周评审") == "李经理说下周评审")
    #expect(glossary.correcting("张工和夏总确认") == "张工和夏总确认")
}

@Test func latinAliasesOnlyMatchWholeWords() {
    let glossary = TranscriptionGlossary(entries: ["MeetScribe=MeatScribe"])
    #expect(glossary.correcting("Open MeatScribe today") == "Open MeetScribe today")
    #expect(glossary.correcting("MeatScribed version") == "MeatScribed version")
    let chinese = TranscriptionGlossary(entries: ["MeetScribe=米特"])
    #expect(chinese.correcting("使用米特记录") == "使用MeetScribe记录")
}
