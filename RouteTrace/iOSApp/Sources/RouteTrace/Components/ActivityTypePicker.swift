import RouteTraceShared
import SwiftUI

/// Picks an activity in two steps: how you move (foot, bike, water, snow), then the type.
/// Lists what changes for the chosen type, so e.g. a kayaker knows why there are no turn prompts.
struct ActivityTypePicker: View {
    @Binding var selection: ActivityKind

    @State private var mode: ActivityMode

    init(selection: Binding<ActivityKind>) {
        _selection = selection
        _mode = State(initialValue: selection.wrappedValue.mode)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker("Mode", selection: $mode) {
                ForEach(ActivityMode.allCases) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }
            .pickerStyle(.segmented)

            FlowLayout(spacing: 8) {
                ForEach(mode.kinds) { kind in
                    chip(for: kind)
                }
            }

            if !selection.behaviourSummary.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(selection.behaviourSummary, id: \.self) { line in
                        Label(line, systemImage: "checkmark")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .labelStyle(BulletLabelStyle())
                    }
                }
            }
        }
        .padding(.vertical, 6)
        .onChange(of: mode) { _, newMode in
            // Switching mode picks that mode's first type so the selection always matches.
            if selection.mode != newMode, let first = newMode.kinds.first {
                selection = first
            }
        }
        .onChange(of: selection) { _, kind in
            if kind.mode != mode { mode = kind.mode }
        }
    }

    private func chip(for kind: ActivityKind) -> some View {
        let isSelected = kind == selection
        return Button {
            selection = kind
        } label: {
            Label(kind.displayName, systemImage: kind.systemImage)
                .font(.subheadline.weight(isSelected ? .semibold : .regular))
                .padding(.horizontal, 12)
                .frame(minHeight: 36)
                .foregroundStyle(isSelected ? Color.white : Color.primary)
                .background(isSelected ? kind.tint : Color(.tertiarySystemFill), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct BulletLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            configuration.icon.font(.caption2.weight(.bold))
            configuration.title
        }
    }
}

/// Lays children out left to right, wrapping onto new lines.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.reduce(0) { $0 + $1.height } + spacing * CGFloat(max(0, rows.count - 1))
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = [Row()]
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let needed = rows[rows.count - 1].indices.isEmpty ? size.width : rows[rows.count - 1].width + spacing + size.width
            if needed > width, !rows[rows.count - 1].indices.isEmpty {
                rows.append(Row())
            }
            var row = rows[rows.count - 1]
            row.width = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            row.height = max(row.height, size.height)
            row.indices.append(index)
            rows[rows.count - 1] = row
        }
        return rows.filter { !$0.indices.isEmpty }
    }
}
