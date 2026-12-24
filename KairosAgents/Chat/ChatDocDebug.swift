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

/// Memory check: a chat's Documents with 24 large photos (48 megapixels each, about 190 MB apiece once decoded
/// at full size) and three PDFs, opened in the viewer. The badge shows the app's memory now and at its peak.
/// iOS stops the app near 3 GB on a 6 GB phone; before the fix this chat would need about 4.6 GB for the photos alone.
struct DocMemoryViewer: View {
    private struct Shown: Identifiable {
        let id = 0
        let files: [ChatFile]
    }
    @State private var shown: Shown?

    var body: some View {
        Palette.ground.ignoresSafeArea()
            .task {
                DocMemoryLog.write("start, memory \(FootprintBadge.megabytes()) MB")
                let files = await DocDebugFiles.heavy()
                DocMemoryLog.write("made \(files.count) files, memory \(FootprintBadge.megabytes()) MB")
                shown = Shown(files: files)
            }
            .sheet(item: $shown) { shown in
                FileViewer(files: shown.files, index: 0, load: { _ in throw ChatFailure("Not paired.") })
                    .overlay(alignment: .bottom) { FootprintBadge().padding(.bottom, 70) }
                    .kSheet()
            }
    }
}

/// A line per step in Documents/doc-memory.log, which the screenshot script copies out with the pictures.
enum DocMemoryLog {
    static func write(_ line: String) {
        guard let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let url = folder.appendingPathComponent("doc-memory.log")
        let text = "\(Date().timeIntervalSince1970) \(line)\n"
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(Data(text.utf8))
            try? handle.close()
        } else {
            try? Data(text.utf8).write(to: url)
        }
    }
}

/// The app's own memory (what iOS counts against its limit), now and the highest seen while on screen.
struct FootprintBadge: View {
    static let asked = UserDefaults.standard.bool(forKey: "kMemory")
    @State private var now = 0
    @State private var peak = 0
    /// How often "-kScreen openpasted" opened its chat.
    static var openings = 0
    /// How many characters were copied last, for the checks.
    @State private var copied = 0
    @State private var copies = UIPasteboard.general.changeCount

    var body: some View {
        Text(verbatim: "Memory \(now) MB, peak \(peak) MB\(Self.asked ? ", copied \(copied), openings \(Self.openings)" : "")")
            .font(.system(size: 15, weight: .semibold).monospacedDigit())
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .frame(height: 32)
            .background(Color.black.opacity(0.75), in: Capsule())
            .accessibilityIdentifier("memory")
            .task {
                while !Task.isCancelled {
                    now = FootprintBadge.megabytes()
                    if now > peak { DocMemoryLog.write("viewer peak \(now) MB") }
                    // The system's own highest count: a moment while the screen was busy is in it too.
                    peak = max(peak, now, FootprintBadge.megabytes(highest: true))
                    if Self.asked, UIPasteboard.general.changeCount != copies {
                        copies = UIPasteboard.general.changeCount
                        copied = UIPasteboard.general.string?.count ?? 0
                    }
                    try? await Task.sleep(for: .milliseconds(150))
                }
            }
    }

    static func megabytes(highest: Bool = false) -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return result == KERN_SUCCESS ? (highest ? Int(info.ledger_phys_footprint_peak / 1_048_576) : Int(info.phys_footprint / 1_048_576)) : -1
    }
}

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

    /// 24 photos of 6000 by 8000 pixels (one JPEG made once, shared) and three PDFs.
    static func heavy() async -> [ChatFile] {
        let photo: Data = await Task.detached(priority: .userInitiated) {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let size = CGSize(width: 6000, height: 8000)
            let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
                for row in 0..<16 {
                    for column in 0..<12 {
                        UIColor(hue: CGFloat((row * 12 + column) % 37) / 37, saturation: 0.5, brightness: 0.8, alpha: 1).setFill()
                        context.fill(CGRect(x: column * 500, y: row * 500, width: 500, height: 500))
                    }
                }
            }
            return image.jpegData(compressionQuality: 0.85) ?? Data()
        }.value
        var files: [ChatFile] = []
        for number in 1...24 {
            files.append(ChatFile(id: "debug-photo-\(number)", name: "Photo \(number).jpg", kind: .image, size: photo.count, local: photo))
        }
        for number in 1...3 {
            files.append(ChatFile(id: "debug-plan-\(number)", name: "Plan \(number).pdf", kind: .pdf, size: pdf.count, local: pdf))
        }
        return files
    }

    static let text = Data(String(repeating: "A note from the desktop.\n", count: 30).utf8)
    static let csv = Data("Item,Cost\nRent,1200\nPower,90\nInternet,60\n".utf8)
}
#endif
