import XCTest
@testable import BazucaTransfer

/// The questions about items that are already in the destination, answered here as the user would.
@MainActor
final class ReplaceTests: XCTestCase {
    private let names = ["a.txt", "b.txt", "c.txt", "d.txt"]

    /// Starts `askReplacing` and answers each question it shows with the next of `answers`; returns what it decided
    /// and the questions it asked.
    private func run(_ items: [String], existing: Set<String>, answers: [DialogAnswer])
        async -> (result: (go: [String], replacing: [String])?, asked: [AppDialog]) {
        let app = AppModel()
        let task = Task { await app.askReplacing(items, name: { $0 }, isFolder: { _ in false }, existing: existing, in: "/www", how: .transfer) }
        var asked: [AppDialog] = []
        var answers = answers
        while true {
            // The next question, or the end.
            var waited = 0
            while app.dialogs.isEmpty && waited < 50 { await Task.yield(); try? await Task.sleep(for: .milliseconds(10)); waited += 1 }
            guard let dialog = app.dialogs.first, !answers.isEmpty else { break }
            asked.append(dialog)
            app.answer(dialog, answers.removeFirst())
        }
        return (await task.value, asked)
    }

    func testNothingThere() async {
        let (result, asked) = await run(names, existing: ["other.txt"], answers: [])
        XCTAssertEqual(result?.go, names)
        XCTAssertEqual(result?.replacing, [])
        XCTAssertTrue(asked.isEmpty)
    }

    /// One clash on its own: Stop or Replace only.
    func testSingle() async {
        let (result, asked) = await run(["a.txt"], existing: ["a.txt"], answers: [DialogAnswer(choice: .confirm)])
        XCTAssertEqual(result?.replacing, ["a.txt"])
        XCTAssertNil(asked[0].alternateTitle)
        XCTAssertNil(asked[0].checkboxTitle)
        XCTAssertTrue(asked[0].names.isEmpty)
    }

    /// The first question lists every clash and offers the same answer for the rest.
    func testSkipAllWithCheckbox() async {
        let (result, asked) = await run(names, existing: ["b.txt", "c.txt", "d.txt"],
                                        answers: [DialogAnswer(choice: .alternate, checked: true)])
        XCTAssertEqual(asked.count, 1)
        XCTAssertEqual(asked[0].names, ["b.txt", "c.txt", "d.txt"])
        XCTAssertEqual(asked[0].checkboxTitle, "Do the same for the other 2")
        XCTAssertEqual(asked[0].alternateTitle, "Skip")
        XCTAssertEqual(result?.go, ["a.txt"])
        XCTAssertEqual(result?.replacing, [])
    }

    func testOneByOne() async {
        let (result, asked) = await run(names, existing: ["b.txt", "c.txt", "d.txt"],
                                        answers: [DialogAnswer(choice: .confirm), DialogAnswer(choice: .alternate),
                                                  DialogAnswer(choice: .confirm)])
        XCTAssertEqual(asked.count, 3)
        XCTAssertTrue(asked[1].names.isEmpty)  // only the first lists them
        XCTAssertNil(asked[2].checkboxTitle)   // nothing left after the last
        XCTAssertEqual(result?.go, ["a.txt", "b.txt", "d.txt"])
        XCTAssertEqual(result?.replacing, ["b.txt", "d.txt"])
    }

    func testReplaceRestAfterFirst() async {
        let (result, asked) = await run(names, existing: ["a.txt", "b.txt", "c.txt"],
                                        answers: [DialogAnswer(choice: .alternate), DialogAnswer(choice: .confirm, checked: true)])
        XCTAssertEqual(asked.count, 2)
        XCTAssertEqual(result?.go, ["b.txt", "c.txt", "d.txt"])
        XCTAssertEqual(result?.replacing, ["b.txt", "c.txt"])
    }

    func testStop() async {
        let (result, _) = await run(names, existing: ["a.txt", "b.txt"],
                                    answers: [DialogAnswer(choice: .confirm), DialogAnswer(choice: .cancel)])
        XCTAssertNil(result)
    }
}
