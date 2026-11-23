import AppKit
import SwiftUI

/// An empty area that moves the window, like a title bar: drag to move, double-click to zoom.
///
/// WHY: the window hides its title bar (`.windowStyle(.hiddenTitleBar)`) so the rail and the
/// pages reach the top edge; without this the window could only be moved by its edges. Placed
/// as the background of the rail's head and of each page header, so the controls on top of it
/// keep their own clicks.
struct WindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }

        override func mouseDown(with event: NSEvent) {
            guard let window else { return }
            if event.clickCount == 2 {
                // The user's choice in System Settings › Desktop & Dock ("double-click a
                // window's title bar to…"), as a real title bar does.
                let action = UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") ?? "Maximize"
                if action == "Minimize" { window.performMiniaturize(nil) }
                else if action != "None" { window.performZoom(nil) }
            } else {
                window.performDrag(with: event)
            }
        }
    }
}

/// The way back from a list of logs to the page of their iPhone: "‹ iPhone de Sam".
struct PageBack {
    let name: String
    let action: @MainActor () -> Void
}

/// The head of every page: the way back when it is one level down, its title and subtitle,
/// where it stands (a chip), its actions on the right. Replaces the system toolbar, which the
/// hidden title bar removes.
struct PageHeader<Actions: View>: View {
    var title: Text?
    var subtitle: Text?
    var status: StatusChip?
    var back: PageBack? = nil
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            if let back {
                Button(action: back.action) {
                    HStack(spacing: 5) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text(verbatim: back.name)
                            .lineLimit(1)
                    }
                }
                .buttonStyle(HeaderButtonStyle())
                .frame(maxWidth: 200, alignment: .leading)
                .fixedSize()
                .help(Text("Back to \(back.name)", bundle: .module))
                .accessibilityLabel(Text("Back to \(back.name)", bundle: .module))
            }
            if title != nil || subtitle != nil {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 10) {
                        if let title {
                            title
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(Color.ink)
                                .lineLimit(1)
                        }
                        status
                    }
                    if let subtitle {
                        subtitle
                            .font(.system(size: 12))
                            .foregroundStyle(Color.inkFaint)
                            .lineLimit(1)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: 12)
            HStack(spacing: 8) { actions() }
        }
        .padding(.horizontal, PageMetrics.margin)
        .frame(height: 62)
        .frame(maxWidth: .infinity)
        .background(WindowDragArea())
    }
}

extension PageHeader where Actions == EmptyView {
    init(title: Text?, subtitle: Text? = nil, status: StatusChip? = nil) {
        self.init(title: title, subtitle: subtitle, status: status) { EmptyView() }
    }
}

/// A quiet button (Export, order, Full text…): the card's cream with the panels' border, so it
/// reads as a button on the paper and inside a panel alike.
struct HeaderButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(Color.ink)
            .padding(.horizontal, 11)
            .frame(height: 28)
            .background(configuration.isPressed ? Color.well : Color.card,
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.surfaceStroke, lineWidth: 1)
            }
    }
}

/// The search field of the logs header: a rounded well, the magnifier, a clear button.
struct HeaderSearchField: View {
    @Binding var text: String
    let prompt: Text
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color.inkFaint)
            TextField(text: $text, prompt: prompt) { prompt }
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .foregroundStyle(Color.ink)
                .focused($isFocused)
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.inkFaint)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Clear search", bundle: .module))
            }
        }
        .padding(.horizontal, 10)
        .frame(width: 220, height: 30)
        .background(Color.rail, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.accent.opacity(isFocused ? 0.45 : 0), lineWidth: 1)
        }
        // ⌘F reaches the field, as the system search field did.
        .background {
            Button("") { isFocused = true }
                .keyboardShortcut("f", modifiers: .command)
                .opacity(0)
                .accessibilityHidden(true)
        }
    }
}
