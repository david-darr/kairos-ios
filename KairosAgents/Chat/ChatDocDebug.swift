import SwiftUI
import UIKit

#if DEBUG
/// Pictures: real documents (a PDF and a text file, bytes made on the phone) opened in the chat's file viewer,
/// the same sheet a chat shows when a document is tapped. The system preview runs here as it does when paired.
struct DocDebugViewer: View {
    /// Which file the viewer opens on.
    let start: Int
    @State private var shown: Int?

    var body: some View {
        Palette.ground.ignoresSafeArea()
            .onAppear { shown = start }
            .sheet(item: Binding(get: { shown.map(DocDebugStart.init) }, set: { shown = $0?.id })) { item in
                FileViewer(files: DocDebugFiles.all, index: item.id, load: { _ in throw ChatFailure("Not paired.") }).kSheet()
            }
    }
}

private struct DocDebugStart: Identifiable { let id: Int }

enum DocDebugFiles {
    static let all: [ChatFile] = [
        ChatFile(id: "debug-doc-pdf", name: "Quarterly plan.pdf", kind: .pdf, size: pdf.count, local: pdf),
        ChatFile(id: "debug-doc-text", name: "Notes.txt", kind: .text, size: text.count, local: text),
        ChatFile(id: "debug-doc-csv", name: "Budget.csv", kind: .sheet, size: csv.count, local: csv),
    ]

    static let pdf: Data = {
        let page = CGRect(x: 0, y: 0, width: 612, height: 792)
        return UIGraphicsPDFRenderer(bounds: page).pdfData { context in
            for number in 1...3 {
                context.beginPage()
                let title = "Quarterly plan, page \(number)" as NSString
                title.draw(at: CGPoint(x: 72, y: 72), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 28)])
                let body = String(repeating: "A line of plain text on the page. ", count: 40) as NSString
                body.draw(in: CGRect(x: 72, y: 130, width: 468, height: 600), withAttributes: [.font: UIFont.systemFont(ofSize: 14)])
            }
        }
    }()

    static let text = Data(String(repeating: "A note from the desktop.\n", count: 30).utf8)
    static let csv = Data("Item,Cost\nRent,1200\nPower,90\nInternet,60\n".utf8)
}
#endif
