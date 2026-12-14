import PhotoCore
import SwiftUI

/// Histogram, the settings of the current tool, and a way to start over.
struct InspectorView: View {
    @EnvironmentObject var model: EditorModel

    var body: some View {
        VStack(spacing: 0) {
            HistogramView(histogram: model.rendered?.histogram ?? Histogram())
                .padding(.horizontal, 18).padding(.top, 16).padding(.bottom, 8)
            Theme.line.frame(height: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) { ToolSettings() }.padding(.bottom, 12)
            }
            .id(model.tool == .whiteBalance ? .none : model.tool) // each tool starts at the top
            Theme.line.frame(height: 1)
            Button("Reset all edits") { model.resetAll() }.buttonStyle(QuietButton())
                .disabled(model.settings == EditSettings()).frame(height: 40)
        }
        .disabled(model.source == nil)
        .opacity(model.source == nil ? 0.45 : 1)
    }
}
