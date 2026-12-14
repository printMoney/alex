import SwiftUI

public struct ModelPickerView: View {
    @Bindable var viewModel: ChatViewModel
    @State private var isPopoverPresented = false

    public var body: some View {
        Button {
            isPopoverPresented.toggle()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "cpu")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.accentColor)

                Text(viewModel.selectedModel?.displayName ?? (viewModel.models.isEmpty ? "No Models" : "Select Model"))
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)

                if let model = viewModel.selectedModel {
                    if model.capabilities.supportsVision {
                        Image(systemName: "eye")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.purple)
                    }
                    if model.capabilities.supportsTools {
                        Image(systemName: "wrench.and.screwdriver")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.orange)
                    }
                    if let size = model.capabilities.parameterSize {
                        Text(size)
                            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }

                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .liquidGlassCapsule(interactive: true)
        .popover(isPresented: $isPopoverPresented, arrowEdge: .bottom) {
            modelListPopover
        }
        .help("Switch local Ollama model mid-chat")
    }

    private var modelListPopover: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Local Ollama Models")
                        .font(.system(size: 13.5, weight: .semibold))
                    Text("Switch anytime — your chat history stays intact.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button {
                    Task { await viewModel.refreshModels() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 12))
                }
                .buttonStyle(.borderless)
                .disabled(viewModel.isRefreshingModels)
                .help("Refresh installed models")
            }

            Divider()

            if viewModel.models.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("No local models found yet.")
                        .font(.system(size: 13, weight: .medium))
                    Text("Pull a model with Ollama once, then click Refresh:")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    Text("ollama pull gemma4")
                        .font(.system(size: 12, design: .monospaced))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                        .textSelection(.enabled)
                }
                .padding(.vertical, 8)
            } else {
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(viewModel.models) { model in
                            let isSelected = model.name == viewModel.selectedModelName
                            let isLoaded = viewModel.loadedModelNames.contains(model.name)

                            Button {
                                viewModel.selectModel(model.name)
                                isPopoverPresented = false
                            } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack {
                                        HStack(spacing: 6) {
                                            Circle()
                                                .fill(isLoaded ? Color.green : Color.secondary.opacity(0.3))
                                                .frame(width: 7, height: 7)
                                                .help(isLoaded ? "Loaded in memory" : "Stored on disk")
                                            Text(model.displayName)
                                                .font(.system(size: 13, weight: .semibold))
                                        }

                                        Spacer()

                                        Text(model.formattedDiskSize)
                                            .font(.system(size: 11))
                                            .foregroundStyle(.secondary)

                                        if isSelected {
                                            Image(systemName: "checkmark")
                                                .font(.system(size: 11, weight: .bold))
                                                .foregroundStyle(Color.accentColor)
                                        }
                                    }

                                    CapabilityBadgesRow(capabilities: model.capabilities, compact: true)
                                }
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    isSelected ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.03),
                                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(
                                            isSelected ? Color.accentColor.opacity(0.35) : Color.primary.opacity(0.06),
                                            lineWidth: 0.75
                                        )
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(maxHeight: 300)
            }
        }
        .padding(14)
        .frame(width: 360)
    }
}
