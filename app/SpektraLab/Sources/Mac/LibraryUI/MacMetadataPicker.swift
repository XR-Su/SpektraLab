// The persistent picture strip edits colour labels without changing old rating metadata.
import SwiftUI

struct MacMetadataPicker: View {
    enum Field: String { case color }
    let field: Field
    let images: [MacImage]
    var compact = false
    @Environment(AppServices.self) private var model

    private var colors: Set<MacColorLabel?> { Set(images.map { $0.colorLabel == .unlabelled ? nil : $0.colorLabel }) }
    private var editable: Bool { !images.isEmpty && images.allSatisfy { image in
        MacLibraryUI.store(model).sources.first { $0.id == image.id.source }?.isHelperBacked == true
    } }
    private var value: String {
        colors.count > 1 ? L("Mixed") : MacWords.colorName(images.first?.colorLabel?.rawValue ?? 0)
    }

    var body: some View {
        Menu {
            Button { setColor(.unlabelled) } label: {
                if colors == [nil] { Label(L("None"), systemImage: "checkmark") } else { Text(L("None")) }
            }
            ForEach(MacColorLabel.allCases.filter { $0 != .unlabelled }, id: \.self) { color in
                Button { setColor(color) } label: {
                    Label(MacWords.colorName(color.rawValue), systemImage: colors == [color] ? "checkmark" : "circle.fill")
                        .tint(MacWords.color(color.rawValue))
                }
            }
        } label: {
            HStack(spacing: MacMetric.pt(4)) {
                if compact {
                    RoundedRectangle(cornerRadius: MacMetric.pt(2))
                        .fill(colors.count == 1 ? (MacWords.color(images.first?.colorLabel?.rawValue ?? 0) ?? Theme.faint) : Theme.dim)
                        .frame(width: MacMetric.pt(10), height: MacMetric.pt(10))
                } else {
                    Text(value).font(MacMetric.font(12)).foregroundStyle(Theme.text)
                }
                Image(systemName: "chevron.down").font(MacMetric.font(8, .semibold)).foregroundStyle(Theme.dim)
            }
            .padding(.horizontal, MacMetric.pt(3))
            .frame(minHeight: MacMetric.pt(24))
            .contentShape(Rectangle())
        }
        .menuIndicator(.hidden)
        .disabled(!editable)
        .accessibilityLabel(L("Colour Label"))
        .accessibilityValue(value)
        .accessibilityIdentifier("mac.metadata.\(field.rawValue)")
    }

    private func setColor(_ value: MacColorLabel?) {
        let ids = images.map(\.id)
        Task {
            do { try await MacLibraryUI.store(model).setColorLabel(value, for: ids) }
            catch { MacLibraryActions.shared.refusal = error.localizedDescription }
        }
    }
}
