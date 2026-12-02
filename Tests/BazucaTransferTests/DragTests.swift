import AppKit
import UniformTypeIdentifiers
import XCTest
@testable import BazucaTransfer

/// What a drag out of a pane puts on the pasteboard.
@MainActor
final class DragTests: XCTestCase {
    /// Finder writes the dropped file from the promise; the app's payload comes last, or it becomes the content.
    func testRemotePayloadLast() {
        let session = FileDragSession(items: [], serverID: UUID(), app: AppModel())
        let file = FileItem(name: "index.php", path: "/index.php", isDirectory: false)
        let writer = session.writer(for: file)
        XCTAssertTrue(writer is RemoteItemPromise)
        let types = writer.writableTypes(for: NSPasteboard(name: NSPasteboard.Name("bt-drag-test")))
        XCTAssertEqual(types.last, RemoteItemPromise.payloadType)
        XCTAssertGreaterThan(types.count, 1)
    }

    /// A drag of several items comes as one provider per item: a drop in the app gets all of them.
    func testDropJoinsItems() async {
        let id = UUID()
        let providers = ["/a", "/b"].map { path in
            let p = NSItemProvider()
            let data = try! JSONEncoder().encode(DragPayload(serverID: id, items: [DragItem(FileItem(name: path, path: path, isDirectory: false))]))
            p.registerDataRepresentation(forTypeIdentifier: UTType.cyberRemoteItems.identifier, visibility: .all) { $0(data, nil); return nil }
            return p
        }
        guard case let .remote(serverID, dropped)? = await DragDrop.load(providers) else { return XCTFail("not remote") }
        XCTAssertEqual(serverID, id)
        XCTAssertEqual(dropped.map(\.path), ["/a", "/b"])
    }
}
