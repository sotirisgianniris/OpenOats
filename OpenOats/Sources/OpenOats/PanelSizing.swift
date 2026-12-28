import AppKit
import SwiftUI

struct PanelDivider: View {
    @Binding var width: Double
    let limits: ClosedRange<Double>
    let standard: Double
    let label: String
    var leading = false
    @GestureState private var dragging = false
    @State private var start: Double?
    @State private var hovering = false

    static func resized(_ start: Double, by distance: Double, leading: Bool, limits: ClosedRange<Double>) -> Double {
        min(limits.upperBound, max(limits.lowerBound, start + (leading ? -distance : distance)))
    }

    private var currentWidth: Double { Self.resized(width, by: 0, leading: false, limits: limits) }

    var body: some View {
        Rectangle().fill(hovering || dragging ? Theme.accent : Theme.line)
            .frame(width: hovering || dragging ? 2 : 1)
            .frame(width: 9, alignment: leading ? .leading : .trailing)
            .contentShape(Rectangle())
            .background(ResizeCursor())
            .onHover { hovering = $0 }
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .updating($dragging) { _, active, _ in active = true }
                .onChanged { value in
                    let origin = start ?? currentWidth
                    start = origin
                    width = Self.resized(origin, by: value.translation.width, leading: leading, limits: limits)
                }
                .onEnded { _ in start = nil })
            .onChange(of: dragging) { if !dragging { start = nil } }
            .onTapGesture(count: 2) { width = standard }
            .help("Drag to resize. Double-click to reset.")
            .accessibilityElement()
            .accessibilityLabel(label)
            .accessibilityValue("\(Int(currentWidth)) points")
            .accessibilityAdjustableAction { direction in
                width = Self.resized(currentWidth, by: direction == .increment ? 16 : -16, leading: false, limits: limits)
            }
    }
}

private struct ResizeCursor: NSViewRepresentable {
    final class CursorView: NSView {
        override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
    func makeNSView(context: Context) -> CursorView { CursorView() }
    func updateNSView(_ view: CursorView, context: Context) {}
}

extension View {
    func resizableDialog(minimum: CGSize, ideal: CGSize) -> some View {
        frame(minWidth: minimum.width, idealWidth: ideal.width, maxWidth: .infinity,
              minHeight: minimum.height, idealHeight: ideal.height, maxHeight: .infinity)
            .background(ResizableSheet(minimum: minimum))
    }
}

private struct ResizableSheet: NSViewRepresentable {
    let minimum: CGSize

    final class WindowObserver: NSView {
        var minimum = CGSize.zero

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            // Wait until SwiftUI attaches the window as a sheet.
            DispatchQueue.main.async { [weak self] in self?.configureSheet() }
        }

        func configureSheet() {
            guard let window, window.isSheet else { return }
            if !window.styleMask.contains(.resizable) { window.styleMask.insert(.resizable) }
            if window.contentMinSize != minimum { window.contentMinSize = minimum }
        }
    }

    func makeNSView(context: Context) -> WindowObserver {
        let view = WindowObserver()
        view.minimum = minimum
        return view
    }

    func updateNSView(_ view: WindowObserver, context: Context) {
        view.minimum = minimum
    }
}
