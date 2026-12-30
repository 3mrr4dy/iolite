import Testing

@testable import HermesKit
@testable import UsualUI

struct AnswerPaceTests {
    private let start = ContinuousClock.now

    /// Whether each tap counts, for a request on screen since `start`.
    private func taps(_ times: [Duration]) -> [Bool] {
        var pace = AnswerPace()
        return times.map { pace.accepts(shownAt: start, now: start + $0) }
    }

    @Test func aTapOnARequestThatJustAppearedDoesntAnswerIt() {
        #expect(taps([.milliseconds(200), AnswerPace.pause]) == [false, true])
        var pace = AnswerPace()
        let beforeShown = pace.accepts(shownAt: nil, now: start)
        #expect(!beforeShown)
    }

    /// The next request was on screen all along, so only the tap before says it's too soon. One
    /// that doesn't count doesn't put off the tap after it.
    @Test func aDoubleTapDoesntAnswerTheNextRequestToo() {
        let tap = Duration.seconds(5)
        #expect(taps([tap, tap + .milliseconds(250), tap + AnswerPace.pause]) == [true, false, true])
    }
}

struct DecisionWordsTests {
    @Test func theQuestionSaysWhoAndHowMuch() {
        #expect(DecisionWords.question(.command, agentName: "Forge") == "Let Forge run a command?")
        #expect(DecisionWords.question(.folder(readWrite: false), agentName: "Forge") == "Let Forge read a folder?")
        #expect(
            DecisionWords.question(.folder(readWrite: true), agentName: "Forge")
                == "Let Forge read and change a folder?")
        #expect(DecisionWords.question(.site, agentName: "Forge") == "Let Forge reach a site?")
    }

    @Test func onlyARightToLeftNameIsIsolated() {
        #expect(DecisionWords.isolated("Forge") == "Forge")
        #expect(DecisionWords.isolated("مساعد") == "\u{2068}مساعد\u{2069}")
    }

    /// Outside a command, Allow Once lasts longer than its name says.
    @Test func allowOnceSaysHowLongItLasts() {
        #expect(DecisionWords.reach(.once, .command) == "This time only")
        #expect(DecisionWords.reach(.once, .folder(readWrite: true)) == "Until the sandbox is off")
        #expect(DecisionWords.reach(.once, .site) == "Until the sandbox is off")
    }

    @Test func aCommandCanAlwaysBeOpenedWhole() {
        for shows in [true, false] {
            for more in [true, false] {
                #expect(DecisionWords.details(.command, showsCommand: shows, hasMoreChoices: more) != nil)
            }
        }
        #expect(DecisionWords.details(.site, showsCommand: true, hasMoreChoices: false) == nil)
        #expect(DecisionWords.details(.site, showsCommand: true, hasMoreChoices: true) == "More Choices")
    }
}
