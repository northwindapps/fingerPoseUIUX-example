import XCTest
@testable import ipadCamera

final class MenuEditorTests: XCTestCase {
    private func drafts(_ menu: StandMenu) -> [MenuDraft] { menu.entries.map { MenuDraft($0, language: menu.language) } }

    func testMenuIsUnchangedByEditingNothing() throws {
        for menu in [StandMenu.sample, .japaneseSample] {
            XCTAssertEqual(try StandMenu(csv: MenuDraft.csv(drafts(menu)), language: menu.language), menu)
        }
    }

    func testTypedText() throws {
        var draft = MenuDraft(kind: .item)
        draft.name = "Dog, \"big\""
        draft.price = "4.5"
        draft.aliases = "large dog、 big dog ,, mega|"
        XCTAssertEqual(try StandMenu(csv: MenuDraft.csv([draft])).entries,
                       [.init(kind: .item, name: "Dog, \"big\"", cents: 450, aliases: ["large dog", "big dog", "mega"], number: 1)])
    }

    func testMistakesPointAtTheEntry() {
        var all = drafts(.sample)
        XCTAssertNil(MenuDraft.problem(in: all, language: .english))
        all[2].number = "1"
        XCTAssertEqual(MenuDraft.problem(in: all, language: .english)?.id, all[2].id)
        XCTAssertEqual(MenuDraft.problem(in: all, language: .english)?.message, "Fries and Hot dog are both number 1.")
        all[2].number = ""
        all[1].price = "free"
        XCTAssertEqual(MenuDraft.problem(in: all, language: .english)?.id, all[1].id)
        XCTAssertEqual(MenuDraft.problem(in: [], language: .english)?.message, "The menu has no items.")
        XCTAssertNil(MenuDraft.problem(in: [], language: .english)?.id)
    }

    func testSaving() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("menu.csv")
        try "my broken menu".write(to: file, atomically: true, encoding: .utf8)
        let store = StandMenuStore(folder: folder)
        XCTAssertNotNil(store.problem)

        try store.save("type,name,price\nitem,Taco,3")
        XCTAssertNil(store.problem)
        XCTAssertEqual(store.menu.entries.map(\.name), ["Taco"])
        XCTAssertEqual(StandMenuStore(folder: folder).menu, store.menu)
        XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent("menu-unread.csv"), encoding: .utf8), "my broken menu",
                       "a file that could not be read is not lost")
        XCTAssertThrowsError(try store.save("nonsense"))
        XCTAssertEqual(store.menu.entries.map(\.name), ["Taco"])
    }
}
