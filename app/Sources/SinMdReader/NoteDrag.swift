import SwiftUI
import UniformTypeIdentifiers

struct NoteDrag {
    static let contentType = UTType(exportedAs: "com.claudesiniakov.sinmdreader.note", conformingTo: .data)

    let url: URL
    let token = Data(UUID().uuidString.utf8)

    func itemProvider() -> NSItemProvider {
        let provider = NSItemProvider()
        provider.registerDataRepresentation(forTypeIdentifier: Self.contentType.identifier, visibility: .ownProcess) { completion in
            completion(token, nil)
            return nil
        }
        return provider
    }
}

struct NoteDropTarget: ViewModifier {
    let url: URL
    let isFolder: Bool
    @Binding var drag: NoteDrag?
    let move: (URL, Bool) -> Void

    @State private var height: CGFloat = 0
    @State private var after: Bool?

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            .background {
                if isFolder, after != nil {
                    RoundedRectangle(cornerRadius: 5).fill(Color.accentColor.opacity(0.16))
                }
            }
            .overlay(alignment: after == true ? .bottom : .top) {
                if !isFolder, after != nil {
                    Capsule().fill(Color.accentColor).frame(height: 2)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .onDrop(of: [NoteDrag.contentType], delegate: Destination(url: url, isFolder: isFolder, height: height,
                                                                      drag: $drag, after: $after, move: move))
    }

    private struct Destination: DropDelegate {
        let url: URL
        let isFolder: Bool
        let height: CGFloat
        @Binding var drag: NoteDrag?
        @Binding var after: Bool?
        let move: (URL, Bool) -> Void

        func validateDrop(info: DropInfo) -> Bool {
            guard let source = drag?.url, info.hasItemsConforming(to: [NoteDrag.contentType]) else { return false }
            if isFolder { return source.deletingLastPathComponent().path != url.path }
            return source.path != url.path
        }

        func dropEntered(info: DropInfo) { after = info.location.y >= height / 2 }

        func dropUpdated(info: DropInfo) -> DropProposal? {
            after = info.location.y >= height / 2
            return DropProposal(operation: .move)
        }

        func dropExited(info: DropInfo) { after = nil }

        func performDrop(info: DropInfo) -> Bool {
            defer { after = nil }
            guard validateDrop(info: info), let source = drag,
                  let provider = info.itemProviders(for: [NoteDrag.contentType]).first else { return false }
            let insertAfter = info.location.y >= height / 2
            drag = nil
            provider.loadDataRepresentation(forTypeIdentifier: NoteDrag.contentType.identifier) { data, _ in
                guard data == source.token else { return }
                Task { @MainActor in move(source.url, insertAfter) }
            }
            return true
        }
    }
}
