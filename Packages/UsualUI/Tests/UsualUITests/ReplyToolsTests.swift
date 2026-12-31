import Foundation
import Testing

@testable import HermesKit
@testable import UsualUI

/// What a finished turn did: beside a Bot's reply, and in a line before a session's answer.
@MainActor
struct ReplyToolsTests {
    private static let user = TranscriptItem.Content.user("Go")

    private func items(_ contents: TranscriptItem.Content...) -> [TranscriptItem] {
        contents.enumerated().map { TranscriptItem(id: $0.offset, content: $0.element) }
    }

    private func step(_ name: String, _ state: ToolStep.State = .done) -> ToolStep {
        ToolStep(id: "\(name)-\(UUID().uuidString)", name: name, context: "SECRET", summary: "SECRET", state: state)
    }

    private func used(_ names: String...) -> TranscriptItem.Content { .activity(names.map { step($0) }) }

    private func index(
        _ items: [TranscriptItem], times: [Int: ReplyTime] = [:], runningFrom start: Int? = nil,
        showsTools: Bool = false, isSession: Bool = false
    ) -> ReplyToolsIndex {
        ReplyToolsIndex(
            items, exchanges: BotExchange.all(in: items), times: times, isRunning: start != nil,
            turnStart: start ?? items.count, showsTools: showsTools, isSession: isSession)
    }

    private func rows(_ items: [TranscriptItem], showsTools: Bool, isSession: Bool = false) -> [Int] {
        let tools = index(items, showsTools: showsTools, isSession: isSession)
        return TranscriptView.rows(
            of: items, cardsAt: items.count, showingTools: showsTools, keeping: tools.standing, beside: tools.told
        ).compactMap { if case .item(let index, _) = $0 { index } else { nil } }
    }

    // MARK: Where the mark goes

    @Test(arguments: [false, true])
    func everyMessageStaysAndTheToolsGoWithTheTurnsLast(showsTools: Bool) {
        let items = self.items(
            Self.user, used("read_file"), .assistant("Looking"), used("terminal"), .assistant("Done"), Self.user,
            .assistant("Hi"))
        #expect(Set(index(items, showsTools: showsTools).marks.keys) == [4])
        #expect(rows(items, showsTools: showsTools) == [0, 2, 4, 5, 6])
    }

    @Test(arguments: [false, true])
    func aTurnThatEndedWithoutAReplyKeepsItsToolsInTheirPlace(showsTools: Bool) {
        let items = self.items(Self.user, used("terminal"), .notice("Stopped"))
        #expect(Set(index(items, showsTools: showsTools).marks.keys) == [1])
        #expect(rows(items, showsTools: showsTools) == [0, 1, 2])
    }

    @Test func theRunningTurnWaits() {
        let items = self.items(
            Self.user, used("patch"), .assistant("A"), Self.user, used("patch"), .assistant("Still at it"))
        #expect(Set(index(items, runningFrom: 4).marks.keys) == [2])
        // Opened while it ran: history has the turn's first part.
        #expect(Set(index(Array(items.prefix(5)), runningFrom: 5).marks.keys) == [2])
    }

    @Test func aTurnHermesStartsItselfIsNotTheOneBefore() {
        let items = self.items(Self.user, used("patch"), .assistant("A"), used("terminal"), .assistant("B"))
        let marks = index(items, times: [2: ReplyTime(steps: [], seconds: 9)]).marks
        #expect(marks[2]?.label == "Worked on files")
        #expect(marks[4]?.label == "Ran commands")
    }

    @Test func aToolThatRunsAfterTheReplyIsStillItsOwn() {
        let saved = step("memory")
        let items = self.items(Self.user, used("patch"), .assistant("A"), .activity([saved]))
        let time = ReplyTime(
            steps: [.init(id: saved.id, kind: .tool(name: saved.name, context: ""), seconds: 1)], seconds: 9)
        let found = index(items, times: [2: time])
        #expect(Set(found.marks.keys) == [2])
        #expect(found.marks[2]?.used.count == 2)
    }

    @Test func aTurnThatOnlyTalkedOrReasonedHasNone() {
        #expect(index(items(Self.user, .assistant("Hi"))).marks.isEmpty)
        #expect(index(items(Self.user, used("think"), .assistant("Hi"))).marks.isEmpty)
    }

    // MARK: A session

    @Test(arguments: [false, true])
    func aSessionsLineGoesAboveTheWholeAnswerAndTakesTheStepsRows(showsTools: Bool) throws {
        let saved = step("memory")
        let items = self.items(
            Self.user, used("read_file"), .assistant("Looking"), used("terminal"), .assistant("Done"),
            .assistant("One more thing"), .activity([saved]))
        let time = ReplyTime(
            steps: [.init(id: saved.id, kind: .tool(name: saved.name, context: ""), seconds: 1)], seconds: 134.6)
        let found = index(
            items, times: [5: time], showsTools: showsTools, isSession: true)
        #expect(found.marks.isEmpty)
        #expect(Set(found.works.keys) == [4])
        let work = try #require(found.works[4])
        #expect(work.title == "Worked for 2m 14s")
        #expect(work.spoken == "Worked for 2 minutes, 14 seconds")
        #expect(work.tools?.used.count == 3)
        #expect(rows(items, showsTools: showsTools, isSession: true) == [0, 2, 4, 5])
    }

    @Test func aSessionNobodyTimedSaysWhatItUsed() {
        let items = self.items(
            Self.user, .activity([step("web_search"), step("terminal", .failed)]), .assistant("Done"))
        #expect(index(items, isSession: true).works[2]?.spoken == "Used 2 tools, 1 call didn’t work")
        // Too quick to say.
        let quick = [2: ReplyTime(steps: [], seconds: 4.9)]
        #expect(index(items, times: quick, isSession: true).works[2]?.title == "Used 2 tools")
    }

    @Test func aSessionThatOnlyThoughtHasATimeAndNothingToOpen() throws {
        let items = self.items(Self.user, .assistant("Hi"))
        #expect(index(items, isSession: true).works.isEmpty)
        let work = index(items, times: [1: ReplyTime(steps: [], seconds: 12)], isSession: true).works[1]
        #expect(try #require(work).title == "Worked for 12s")
        #expect(work?.tools == nil)
    }

    @Test func aStoppedSessionTurnKeepsItsLineWhereItsStepsWere() {
        let items = self.items(Self.user, used("terminal"), .notice("Stopped"))
        #expect(index(items, isSession: true).works[1]?.title == "Ran commands")
        #expect(rows(items, showsTools: false, isSession: true) == [0, 1, 2])
    }

    @Test func aLineBeforeTheAnswerPartsItFromTheMessageAbove() {
        let items = self.items(Self.user, .assistant("Looking"), used("terminal"), .assistant("Done"))
        let found = index(items, isSession: true)
        let lines = found.lines
        #expect(
            !TranscriptView.joins(items, at: 3, dates: [:], showingTools: false, beside: found.told, partedAt: lines)
                .above)
        #expect(
            !TranscriptView.joins(items, at: 1, dates: [:], showingTools: false, beside: found.told, partedAt: lines)
                .below)
    }

    // MARK: What it says

    @Test func theMarkHasEachIconOnceAndThreeAtMost() throws {
        func symbols(_ names: String...) throws -> [String] {
            let work = items(.activity(names.map { step($0) }))
            return try #require(ReplyTools(work, time: nil, showsTools: false)).symbols
        }
        #expect(try symbols("mcp__harbor__search", "mcp__linear__list").count == 1)
        #expect(try symbols("read_file", "terminal", "web_search", "memory", "cronjob").count == 3)
    }

    @Test func itSaysWhatFailedAndNeverHowLongItTook() throws {
        let work = items(.activity([step("web_search"), step("terminal", .failed)]))
        let time = ReplyTime(steps: [], seconds: 134)
        let tools = try #require(ReplyTools(work, time: time, showsTools: false))
        #expect(tools.label == "Used 2 tools, 1 call didn’t work")
    }

    @Test func simpleNamesToolsAndNeverWhatTheyWereGiven() {
        let tools = UsedTool.all(in: [
            step("mcp__harbor__harbor_search_siteCatalog"), step("mcp__harbor__open_page", .failed),
            step("patch", .failed), step("terminal"), step("terminal"), step("think"), step("tool_search"),
        ])
        #expect(tools.map(\.label) == ["Used Harbor", "Couldn’t edit files", "Ran commands"])
        #expect(tools[0].actions.map(\.label) == ["Search site catalog", "Open page"])
        #expect(tools[0].actions.map(\.note) == [nil, "didn’t work"])
        #expect(UsedTool.note(count: tools[2].count, failed: tools[2].failed) == "2 times")
        #expect(!"\(tools)".contains("SECRET"))
    }

    @Test func aPairedMacsToolsReadAsTheWebNamesThem() {
        let tools = UsedTool.all(in: [step("mac_run"), step("mac_run"), step("mac_window", .failed)])
        #expect(tools.map(\.label) == ["Ran commands on Mac", "Couldn’t use a Mac window"])
        #expect(tools.map(\.symbol) == ["desktopcomputer", "desktopcomputer"])
    }

    private func mac(_ name: String, _ operation: MacOperation?, _ state: ToolStep.State = .done) -> ToolStep {
        var step = step(name, state)
        step.operation = operation
        return step
    }

    @Test func aMacsAppCallsAreOneToolWhoseActionsStayInOrder() {
        let tools = UsedTool.all(in: [
            mac("mac_app", .activate), mac("mac_window", .inspect), mac("mac_window", .key), mac("mac_window", .key),
            mac("mac_window", .inspect, .failed), mac("mac_app", nil),
        ])
        #expect(tools.map(\.label) == ["Used an app on Mac"])
        #expect(tools[0].count == 6)
        #expect(
            tools[0].actions.map(\.label)
                == ["Bring app forward", "Read window", "Press key", "Read window", "Another action"])
        #expect(tools[0].actions.map(\.note) == [nil, nil, "2 times", "didn’t work", nil])
        #expect(Set(tools[0].actions.map(\.id)).count == 5)
        #expect(tools[0].detail == nil)
        #expect(!"\(tools)".contains("SECRET"))
    }

    @Test func aToolNobodyCanNameDoesntOpenOntoItsOwnLineAgain() throws {
        let tools = try tools([step("tool_call"), step("tool_call")])
        #expect(tools.summary.title == "Used a connected tool")
        #expect(tools.summary.note == "2 times")
        #expect(tools.used[0].detail == nil)
        #expect(tools.used[0].actions.map(\.label) == ["Which one isn’t shown"])
        #expect(tools.used[0].actions.map(\.note) == ["2 times"])
    }

    @Test func advancedTellsEveryStepInOrderWithItsThinking() throws {
        let (read, run) = (step("read_file"), step("terminal"))
        let time = ReplyTime(
            steps: [
                .init(id: "t0", kind: .thinking, seconds: 4),
                .init(id: read.id, kind: .tool(name: read.name, context: ""), seconds: 1),
                .init(id: "t1", kind: .thinking, seconds: 9),
                .init(id: run.id, kind: .tool(name: run.name, context: ""), seconds: 1),
            ], seconds: 20)
        let work = items(.activity([read, run]), .progress(todos: [], helpers: []))
        let tools = try #require(ReplyTools(work, time: time, showsTools: true))
        #expect(
            tools.entries.map(\.id) == ["thought-t0", "step-\(read.id)", "thought-t1", "step-\(run.id)", "progress-1"])
    }

    // MARK: iPhone's list

    private func tools(_ steps: [ToolStep], time: ReplyTime? = nil, live: LiveActivity? = nil) throws -> ReplyTools {
        try #require(ReplyTools(items(.activity(steps)), time: time, showsTools: false, live: live))
    }

    private func timed(_ name: String, _ seconds: TimeInterval, _ state: ToolStep.State = .done) -> ToolStep {
        var step = step(name, state)
        step.duration = seconds
        return step
    }

    @Test func aRunningKindSaysWhatItsDoingAndKeepsItsRowAsItEnds() throws {
        let before = try tools([timed("terminal", 3), step("terminal", .running)]).used[0]
        #expect(before.state == .running)
        #expect(before.doing == "Running a command")
        #expect(before.seconds == 3)

        let after = try tools([timed("terminal", 3, .failed), timed("terminal", 4, .failed)]).used[0]
        #expect(after.label == "Couldn’t run commands")
        #expect(after.id == before.id)
        #expect(after.seconds == 7)
    }

    @Test(arguments: [("mcp__harbor__search", "Using Harbor"), ("mac_window", "Working in a Mac window")])
    func aRunningToolIsNamedAsItWillBe(tool: String, words: String) throws {
        #expect(try tools([step(tool, .running)]).used[0].doing == words)
    }

    @Test func eachKindSaysHowItWent() throws {
        let used = try tools([
            timed("read_file", 1), timed("patch", 1, .failed), timed("terminal", 1), timed("terminal", 1, .failed),
            timed("web_search", 1), step("web_search"),
        ]).used
        // One search has no time, so it came from history and may have failed.
        #expect(used.map(\.state) == [.done, .failed, .mixed, .ended])
        #expect(used.map(\.detail) == [nil, nil, "1 of 2 didn’t work", "2 times"])
        #expect(used[3].seconds == nil)
    }

    @Test func whatThisDeviceWatchedFillsInWhatHistoryLeavesOut() throws {
        let run = step("terminal")
        let watched = ReplyTime.Step(
            id: run.id, kind: .tool(name: run.name, context: "SECRET"), seconds: 8, failed: true)
        let used = try tools([run], time: ReplyTime(steps: [watched], seconds: 20)).used[0]
        #expect(used.state == .failed)
        #expect(used.seconds == 8)
    }

    @Test(arguments: [("40%", "40%"), ("Reading /etc/passwd", nil), ("/tmp/100%", nil), ("%", nil)])
    func onlyABarePercentageShowsAsProgress(said: String, shown: String?) throws {
        var running = step("image_generate", .running)
        running.progress = said
        #expect(try tools([running]).used[0].progress == shown)
    }

    @Test func aToDoListSaysHowFarItHasGotAndNotWhatIsOnIt() throws {
        var live = LiveActivity()
        live.restoreTodos([
            "todos": [
                ["id": "1", "content": "SECRET", "status": "completed"],
                ["id": "2", "content": "SECRET", "status": "in_progress"],
            ]
        ])
        let list = try tools([step("todo"), step("todo", .running)], live: live)
        #expect(list.used[0].detail == "1 of 2 done")
        #expect(!"\(list.used)".contains("SECRET"))
    }

    @Test func theLineNamesTheFirstTwoKindsAndCountsTheRest() throws {
        let one = try tools([step("terminal"), step("terminal")]).summary
        #expect(one.title == "Ran commands")
        #expect(one.note == "2 times")
        let many = try tools([step("terminal"), step("web_search"), step("patch", .failed), step("memory")]).summary
        #expect(many.title == "Ran commands, searched the web +2")
        #expect(many.note == "1 call didn’t work")
    }

    @Test func aListYouOpenedWhileItRanIsTheOneUnderTheReply() throws {
        let turn = items(Self.user, .activity([step("terminal")]), .assistant("Looking"), used("patch"))
        let live = try #require(ReplyTools(Array(turn[1...]), time: nil, showsTools: false))
        let done = turn + [TranscriptItem(id: 9, content: .assistant("Done"))]
        #expect(index(done).marks[9]?.id == live.id)
        #expect(index(done, isSession: true).works[9]?.tools?.id == live.id)
    }

    @Test func theListTellsEveryStepInTheOrderItCame() throws {
        let story = try tools([
            mac("mac_app", .activate), mac("mac_window", .inspect), step("terminal"), mac("mac_window", .key),
            mac("mac_window", .key), mac("mac_window", .key, .failed), mac("mac_window", .inspect),
            step("mcp__harbor__search", .failed), step("think"), step("tool_search"), step("patch", .failed),
            mac("mac_app", nil), step("terminal", .running),
        ]).story
        #expect(
            story.map(\.title) == [
                "Bring app forward", "Read window", "Ran commands", "Press key", "Press key", "Read window",
                "Used Harbor", "Couldn’t edit files", "Used an app on Mac", "Running a command",
            ])
        #expect(
            story.map(\.note) == [
                nil, nil, nil, "2 times", "didn’t work", nil, "Search · didn’t work", nil, nil, nil,
            ])
        #expect(story.last?.state == .running)
        #expect(Set(story.map(\.id)).count == story.count)
        #expect(!"\(story)".contains("SECRET"))
    }

    @Test func aStepKeepsItsRowAsItEndsAndItsTimesAddUp() throws {
        var run = timed("terminal", 3, .running)
        let before = try tools([run]).story
        run.state = .done
        let after = try tools([run, timed("terminal", 4)]).story
        #expect(after.map(\.id) == before.map(\.id))
        #expect(after[0].seconds == 7)
        #expect(after[0].state == .done)
        // History leaves out how long a call took, and whether it worked.
        #expect(try tools([step("terminal")]).story[0].state == .ended)
    }

    @Test func aLongListKeepsItsNewestStepsInSight() {
        #expect(!ToolStoryFold(count: 8).folds)
        var fold = ToolStoryFold(count: 12)
        #expect(fold.hidden == 6)
        fold.toggle(count: 12)
        #expect(fold.hidden == 0 && fold.folds)
        // Steps came while the earlier ones showed. Folding them again keeps the newest.
        fold.toggle(count: 15)
        #expect(fold.hidden == 9)
    }

    @Test func listsStartClosedAndOnlyATapChangesOne() {
        let lists = OpenToolLists()
        #expect(!lists.isOpen("a"))
        lists.toggle("a")
        #expect(lists.isOpen("a") && !lists.isOpen("b"))
        lists.toggle("a")
        #expect(!lists.isOpen("a"))
    }
}
