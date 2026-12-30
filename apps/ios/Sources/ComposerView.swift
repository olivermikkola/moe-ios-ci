import MoEKit
import PhotosUI
import SwiftUI
import UIKit

struct ComposerView: View {
    @EnvironmentObject private var model: AppModel
    let harnesses: [HarnessInfo]
    @Binding var harness: String
    @Binding var modelID: String
    @Binding var effort: String
    let busy: Bool
    var prefill: String = ""
    var startsFocused = false
    /// Where unsent text is kept while the person is somewhere else.
    var draftKey: String?
    var queued: [QueuedMessage] = []
    var queuePaused = false
    let onSend: (String, [String]) async -> Bool
    var onQueue: ((String, [String]) -> Void)?
    var onRemoveQueued: ((QueuedMessage) -> Void)?
    var onSendQueuedNow: (() async -> Void)?
    var onStop: (() async -> Void)?

    @State private var text = ""
    @State private var images: [String] = []
    /// Photos picked on this phone, so a thumbnail never waits for a download.
    @State private var previews: [String: UIImage] = [:]
    @State private var uploading: UIImage?
    @State private var photo: PhotosPickerItem?
    @State private var showCamera = false
    @State private var showPhotos = false
    @State private var isSending = false
    @State private var beforeDictation = ""
    @State private var isUploading = false
    @State private var error: String?
    @StateObject private var dictation = Dictation()
    @FocusState private var focused: Bool

    private var selectedHarness: HarnessInfo? {
        harnesses.first(where: { $0.id == harness }) ?? harnesses.first
    }

    private var models: [HarnessModel] { selectedHarness?.models ?? [] }
    private var efforts: [String] {
        let values = selectedHarness?.efforts ?? []
        return values.isEmpty ? ["low", "medium", "high"] : values
    }

    private var isEmpty: Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && images.isEmpty
    }

    var body: some View {
        VStack(spacing: 8) {
            if let error {
                Text(error).font(.footnote).foregroundStyle(Theme.danger)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8)
                    .padding(.top, 8)
            }
            if !images.isEmpty || uploading != nil {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(images, id: \.self) { reference in
                            thumbnail(reference)
                                .overlay(alignment: .topTrailing) {
                                    Button {
                                        images.removeAll { $0 == reference }
                                        previews[reference] = nil
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .foregroundStyle(.white, .black.opacity(0.6))
                                            .padding(4)
                                            .frame(width: 40, height: 40, alignment: .topTrailing)
                                            .contentShape(Rectangle())
                                    }
                                    .accessibilityLabel("Remove attachment")
                                    .accessibilityIdentifier("remove-attachment")
                                }
                        }
                        if let uploading {
                            square(uploading)
                                .overlay(Color.black.opacity(0.35))
                                .overlay(ProgressView().tint(.white))
                                .clipShape(RoundedRectangle(cornerRadius: Theme.radiusSmall, style: .continuous))
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel("Uploading photo")
                        }
                    }
                    .padding(.horizontal, 6)
                    .padding(.top, 6)
                }
            }

            if !queued.isEmpty { queuedStrip }
            TextField(busy ? "Add a follow-up" : "Ask MoE", text: $text, axis: .vertical)
                .lineLimit(1...8)
                .focused($focused)
                .textInputAutocapitalization(.sentences)
                .padding(.horizontal, 8)
                .padding(.top, 8)
                .accessibilityIdentifier("composer-input")

            HStack(spacing: 4) {
                Menu {
                    Button { showPhotos = true } label: { Label("Photo Library", systemImage: "photo") }
                    Button { showCamera = true } label: { Label("Camera", systemImage: "camera") }
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 19, weight: .medium))
                        .foregroundStyle(Theme.text)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Attach a photo")
                .accessibilityIdentifier("attach-photo")

                settingsMenu
                Spacer(minLength: 4)

                Button {
                    beforeDictation = text.isEmpty ? "" : text + " "
                    dictation.toggle()
                } label: {
                    Image(systemName: dictation.isRecording ? "waveform" : "mic")
                        .font(.system(size: 18))
                        .foregroundStyle(dictation.isRecording ? Theme.danger : Theme.quiet)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(dictation.isRecording ? "Stop dictation" : "Dictate")
                .accessibilityIdentifier("dictate")

                if busy, let onStop {
                    Button {
                        Task { await onStop() }
                    } label: {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 14, weight: .bold))
                            .frame(width: 36, height: 36)
                            .background(isEmpty ? Theme.accent : Theme.bubbleUser, in: Circle())
                            .foregroundStyle(isEmpty ? Theme.accentInk : Theme.text)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Stop")
                    .accessibilityIdentifier("thread-stop")
                }

                // While the agent works and nothing is typed, Stop is the only choice.
                if !(busy && onStop != nil && isEmpty) {
                    Button {
                        Task { await submit() }
                    } label: {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 16, weight: .bold))
                            .frame(width: 36, height: 36)
                            .background(canSubmit ? Theme.accent : Theme.bubbleUser, in: Circle())
                            .foregroundStyle(canSubmit ? Theme.accentInk : Theme.quiet)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .disabled(!canSubmit)
                    .accessibilityLabel(busy ? "Queue message" : "Send")
                    .accessibilityIdentifier("composer-send")
                }
            }
            // The row holds five controls. Past this size they push each other out.
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        }
        .padding(8)
        .moeFloating(RoundedRectangle(cornerRadius: Theme.radiusLarge, style: .continuous))
        .padding(.horizontal, 12)
        .padding(.top, 10)
        .padding(.bottom, 6)
        .background {
            // Text fades out behind the composer instead of hitting an edge.
            LinearGradient(
                stops: [.init(color: Theme.canvas.opacity(0), location: 0), .init(color: Theme.canvas.opacity(0.92), location: 0.45), .init(color: Theme.canvas, location: 1)],
                startPoint: .top, endPoint: .bottom
            )
            .ignoresSafeArea(edges: .bottom)
            .allowsHitTesting(false)
        }
        .photosPicker(isPresented: $showPhotos, selection: $photo, matching: .images)
        .onAppear {
            if startsFocused { focused = true }
            if let draftKey, let draft = model.drafts[draftKey] {
                text = draft
            } else if !prefill.isEmpty {
                text = prefill
            }
        }
        .onChange(of: text) { _, value in
            if let draftKey { model.drafts[draftKey] = value.isEmpty ? nil : value }
        }
        .onChange(of: dictation.transcript) { _, value in
            if !value.isEmpty { text = beforeDictation + value }
        }
        .onChange(of: dictation.error) { _, value in
            if let value { error = value }
        }
        // Watch the item itself. Its `itemIdentifier` is always nil here, because
        // this picker does not ask for access to the photo library.
        .onChange(of: photo) { _, item in
            guard let item else { return }
            photo = nil
            Task { await load(item) }
        }
        .sheet(isPresented: $showCamera) {
            CameraPicker { image in
                showCamera = false
                if let image { Task { await upload(image) } }
            }
            .ignoresSafeArea()
        }
    }

    private var canSubmit: Bool {
        if busy && onQueue == nil { return false }
        return !(isUploading || isSending || isEmpty)
    }

    @ViewBuilder
    private func thumbnail(_ reference: String) -> some View {
        if let preview = previews[reference] {
            square(preview)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Attached photo")
        } else {
            MessageImage(reference: reference)
                .frame(width: 64, height: 64)
                .clipShape(RoundedRectangle(cornerRadius: Theme.radiusSmall, style: .continuous))
        }
    }

    private func square(_ image: UIImage) -> some View {
        Image(uiImage: image)
            .resizable()
            .scaledToFill()
            .frame(width: 64, height: 64)
            .clipShape(RoundedRectangle(cornerRadius: Theme.radiusSmall, style: .continuous))
    }

    private var queuedStrip: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(queuePaused ? "Paused · tap Send to run" : "Queued · sends when done")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.quiet)
                Spacer(minLength: 4)
                if queuePaused, !busy, let onSendQueuedNow {
                    Button("Send now") {
                        Task { await onSendQueuedNow() }
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.text)
                    .accessibilityIdentifier("queue-send-now")
                }
            }
            ForEach(queued) { item in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(item.text)
                        .font(.footnote)
                        .foregroundStyle(Theme.text)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if !item.images.isEmpty {
                        Image(systemName: "photo")
                            .font(.caption)
                            .foregroundStyle(Theme.quiet)
                    }
                    Button {
                        text = text.isEmpty ? item.text : item.text + "\n" + text
                        images = item.images + images
                        focused = true
                        onRemoveQueued?(item)
                    } label: {
                        Image(systemName: "pencil")
                            .font(.caption)
                            .foregroundStyle(Theme.quiet)
                    }
                    .accessibilityLabel("Edit queued message")
                    Button {
                        onRemoveQueued?(item)
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(Theme.quiet)
                    }
                    .accessibilityLabel("Remove queued message")
                    .accessibilityIdentifier("queue-remove-\(item.id)")
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Theme.bubble, in: RoundedRectangle(cornerRadius: Theme.radiusSmall, style: .continuous))
            }
        }
        .padding(.horizontal, 4)
    }

    private var modelName: String {
        models.first(where: { $0.id == modelID })?.label ?? selectedHarness?.displayName ?? harness
    }

    private var settingsMenu: some View {
        Menu {
            Picker("Agent", selection: Binding(get: { harness }, set: { choose($0) })) {
                ForEach(harnesses) { Text($0.displayName).tag($0.id) }
            }
            .pickerStyle(.menu)
            if !models.isEmpty {
                Picker("Model", selection: $modelID) {
                    Text("Default").tag("")
                    ForEach(models) { Text($0.label).tag($0.id) }
                }
                .pickerStyle(.menu)
            }
            if efforts.count > 1 {
                Picker("Effort", selection: $effort) {
                    ForEach(efforts, id: \.self) { Text($0.capitalized).tag($0) }
                }
                .pickerStyle(.menu)
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: AgentStyle.symbol(harness))
                    .foregroundStyle(AgentStyle.hue(harness))
                Text(modelName).foregroundStyle(Theme.text)
                if efforts.count > 1 { Text(effort.capitalized) }
                Image(systemName: "chevron.down").font(.caption2.weight(.semibold))
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(Theme.quiet)
            .lineLimit(1)
            .frame(height: 44)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("Agent and model")
        .accessibilityValue("\(modelName), \(effort)")
        .accessibilityIdentifier("model-select")
    }

    private func choose(_ id: String) {
        harness = id
        modelID = ""
        effort = harnesses.first(where: { $0.id == id })?.startingEffort() ?? "medium"
    }

    private func submit() async {
        guard canSubmit else { return }
        if dictation.isRecording { dictation.stop() }
        let draft = text
        let attached = images
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let payload = trimmed.isEmpty ? "See the attached image." : trimmed
        if busy {
            guard let onQueue else { return }
            text = ""
            images = []
            error = nil
            onQueue(payload, attached)
            return
        }
        // The field empties at once; a failed send puts everything back.
        text = ""
        images = []
        error = nil
        focused = false
        isSending = true
        let sent = await onSend(payload, attached)
        isSending = false
        if !sent {
            text = text.isEmpty ? draft : draft + "\n" + text
            images = attached + images
            error = model.lastError ?? "Couldn't send that."
        }
    }

    private func load(_ item: PhotosPickerItem) async {
        error = nil
        guard let data = try? await item.loadTransferable(type: Data.self),
              let image = UIImage(data: data) else {
            error = "Couldn't read that photo."
            return
        }
        await upload(image)
    }

    private func upload(_ image: UIImage) async {
        guard let data = prepared(image) else {
            error = "That photo is too large. Try a smaller one."
            return
        }
        isUploading = true
        uploading = image
        defer {
            isUploading = false
            uploading = nil
        }
        if let reference = await model.uploadImage(data, filename: "photo.jpg") {
            previews[reference] = image
            images.append(reference)
            Haptics.tap()
        } else {
            error = model.lastError ?? "Couldn't upload that photo."
        }
    }

    private func prepared(_ image: UIImage) -> Data? {
        let maxSide: CGFloat = 2_048
        let side = max(image.size.width, image.size.height)
        let scale = side > maxSide ? maxSide / side : 1
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let renderer = UIGraphicsImageRenderer(size: size)
        let resized = renderer.image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        var quality: CGFloat = 0.82
        while quality > 0.3 {
            if let data = resized.jpegData(compressionQuality: quality), data.count < 11 * 1024 * 1024 {
                return data
            }
            quality -= 0.12
        }
        return nil
    }

}

struct CameraPicker: UIViewControllerRepresentable {
    let onImage: (UIImage?) -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = UIImagePickerController.isSourceTypeAvailable(.camera) ? .camera : .photoLibrary
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onImage: onImage) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onImage: (UIImage?) -> Void
        init(onImage: @escaping (UIImage?) -> Void) { self.onImage = onImage }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            onImage(info[.originalImage] as? UIImage)
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            onImage(nil)
        }
    }
}
