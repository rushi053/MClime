import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import AVFoundation

// MARK: - UploadSheetView
//
// Three entry points to upload one or more documents:
//
//   • Files (UIDocumentPicker) — anything in iCloud Drive, On My iPhone,
//     or a connected provider. PDF / Word / Excel / images. Multi-select
//     enabled so a tenant can queue a batch in one trip.
//   • Photos (PhotosPicker) — system photo library picker. Up to
//     `maxPhotosSelection` images per pick.
//   • Camera — UIImagePickerController, JPEG-encoded straight into
//     the upload pipeline. Single-shot per the hardware capture flow.
//
// On a successful pick we hand each resulting `PickedFile` to the
// `UploadCoordinator`, which fans out to one in-flight `UploadTask` per
// file. `DriveView` / `FolderDetailView` render those tasks via the
// shared `UploadProgressStrip`. The sheet closes immediately after the
// pick — the user shouldn't be stuck looking at it while a batch of
// 200 MB uploads runs.

struct UploadSheetView: View {
    /// The folder this upload should land in. `nil` means root.
    let parentFolderId: String?

    @Environment(\.dismiss) private var dismiss
    @StateObject private var coordinator = UploadCoordinator.shared

    // Picker presentation state.
    @State private var showFilesPicker: Bool = false
    @State private var showCameraPicker: Bool = false
    @State private var showCameraPriming: Bool = false
    @State private var photosSelection: [PhotosPickerItem] = []
    @State private var isProcessingPhotos: Bool = false

    // Inline error surface (camera unavailable, picker copy failed, etc.)
    @State private var errorMessage: String?

    /// Cap on a single Photos pick. Generous enough for a tenant to
    /// batch a typical receipts dump in one trip while keeping the
    /// memory footprint of `loadTransferable` calls bounded.
    private static let maxPhotosSelection: Int = 10

    init(parentFolderId: String? = nil) {
        self.parentFolderId = parentFolderId
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Spacing.xxl) {
                    headerArt
                    titleBlock
                    optionsCard
                    if let errorMessage {
                        errorBanner(errorMessage)
                            .padding(.horizontal, Spacing.lg)
                    }
                    footerNote
                }
                .padding(.bottom, Spacing.xxl)
            }
            .safeAreaInset(edge: .bottom) {
                MCSecondaryButton(title: "Cancel") {
                    HapticManager.shared.light()
                    dismiss()
                }
                .padding(.horizontal, Spacing.lg)
                .padding(.vertical, Spacing.lg)
                .background(Color.mcBackground)
            }
            .background(Color.mcBackground.ignoresSafeArea())
            .navigationBarHidden(true)
        }
        .sheet(isPresented: $showFilesPicker) {
            DocumentPickerView(
                contentTypes: Self.allowedFileTypes,
                allowsMultipleSelection: true,
                onPick: { picked in
                    showFilesPicker = false
                    guard !picked.isEmpty else { return }
                    startUploads(files: picked)
                },
                onError: { error in
                    showFilesPicker = false
                    errorMessage = error.localizedDescription
                }
            )
            .ignoresSafeArea()
        }
        .fullScreenCover(isPresented: $showCameraPicker) {
            CameraPickerView(
                onPick: { file in
                    showCameraPicker = false
                    startUploads(files: [file])
                },
                onCancel: {
                    showCameraPicker = false
                },
                onError: { error in
                    showCameraPicker = false
                    errorMessage = error.localizedDescription
                }
            )
            .ignoresSafeArea()
        }
        .sheet(isPresented: $showCameraPriming) {
            PermissionPrimingSheet.camera(
                onContinue: {
                    showCameraPriming = false
                    Task { await requestCameraAndOpen() }
                }
            )
            .presentationDetents([.medium])
            .interactiveDismissDisabled(true)
        }
        .onChange(of: photosSelection) { _, newValue in
            guard !newValue.isEmpty else { return }
            Task {
                await handlePhotosPick(newValue)
                photosSelection = []
            }
        }
    }

    // MARK: - Sections

    private var headerArt: some View {
        ZStack {
            Circle()
                .fill(Color.mcSurface)
                .frame(width: 88, height: 88)

            Circle()
                .strokeBorder(Color.mcAccent.opacity(0.2), lineWidth: 1.5)
                .frame(width: 88, height: 88)

            Image(systemName: "arrow.up.doc.fill")
                .font(.system(size: 32, weight: .medium))
                .foregroundStyle(Color.mcAccent)
        }
        .cardShadowLight()
        .padding(.top, Spacing.xxxl)
    }

    private var titleBlock: some View {
        VStack(spacing: Spacing.sm) {
            Text("Upload Document")
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(Color.mcTextPrimary)

            Text("Choose a source. Files up to 50 MB upload directly; larger files use multi-part upload.")
                .font(.system(size: 14))
                .foregroundStyle(Color.mcTextSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, Spacing.xl)
        }
    }

    private var optionsCard: some View {
        VStack(spacing: 0) {
            UploadOptionRow(
                icon: "folder",
                title: "Browse Files",
                subtitle: "Choose from iCloud Drive, On My iPhone, or providers",
                isProgress: false
            ) {
                HapticManager.shared.light()
                errorMessage = nil
                showFilesPicker = true
            }

            MCDivider().padding(.horizontal, Spacing.lg)

            PhotosPicker(
                selection: $photosSelection,
                maxSelectionCount: Self.maxPhotosSelection,
                matching: .images
            ) {
                UploadOptionRowContent(
                    icon: "photo.on.rectangle",
                    title: "Photos",
                    subtitle: "Pick up to \(Self.maxPhotosSelection) photos from your library",
                    isProgress: isProcessingPhotos
                )
            }
            .buttonStyle(.plain)
            .simultaneousGesture(TapGesture().onEnded {
                HapticManager.shared.light()
                errorMessage = nil
            })

            MCDivider().padding(.horizontal, Spacing.lg)

            UploadOptionRow(
                icon: "camera",
                title: "Take Photo",
                subtitle: "Capture a document with the camera",
                isProgress: false
            ) {
                HapticManager.shared.light()
                errorMessage = nil
                Task { await tryOpenCamera() }
            }
        }
        .background(Color.mcSurface)
        .clipShape(RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous))
        .cardShadow()
        .padding(.horizontal, Spacing.lg)
    }

    private var footerNote: some View {
        // Backed by `URLSession.background(...)` — uploads continue
        // even after you switch apps or lock the device. iOS may
        // delay them on Low Power Mode or metered cellular but they
        // resume automatically when conditions allow.
        Text("Uploads continue in the background — switch apps or lock your device, your files keep transferring.")
            .font(.system(size: 12))
            .foregroundStyle(Color.mcTextSecondary)
            .multilineTextAlignment(.center)
            .padding(.horizontal, Spacing.xxl)
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: Spacing.sm) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Color.mcDestructive)
                .font(.system(size: 13, weight: .semibold))
                .padding(.top, 2)
            Text(message)
                .font(.system(size: 13))
                .foregroundStyle(Color.mcTextPrimary)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
        .padding(Spacing.md)
        .background(Color.mcDestructive.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: CornerRadius.button, style: .continuous))
    }

    // MARK: - Camera

    /// Branches on the current camera authorization status:
    ///
    ///   • `.notDetermined` → show the in-app priming sheet first so the
    ///     user understands *why* we need the camera before iOS shows
    ///     its one-shot system prompt.
    ///   • `.authorized` → open the camera picker immediately.
    ///   • `.denied` / `.restricted` → surface a "Camera access denied"
    ///     banner; the user has to flip the switch in Settings, which
    ///     we can't trigger from inside the app.
    private func tryOpenCamera() async {
        switch CameraAuthorization.status {
        case .authorized:
            showCameraPicker = true
        case .notDetermined:
            showCameraPriming = true
        case .denied, .restricted:
            errorMessage = CameraError.authorizationDenied.errorDescription
        @unknown default:
            errorMessage = CameraError.authorizationDenied.errorDescription
        }
    }

    /// Called from the priming sheet's "Allow" CTA. Triggers the iOS
    /// system prompt and, on success, opens the camera picker.
    private func requestCameraAndOpen() async {
        let granted = await CameraAuthorization.requestIfNeeded()
        if granted {
            showCameraPicker = true
        } else {
            errorMessage = CameraError.authorizationDenied.errorDescription
        }
    }

    // MARK: - Photos

    /// Materializes every picked photo into a temp file and queues each
    /// one as its own upload. Per-item failures don't abort the batch —
    /// we collect any errors and surface them as a single inline
    /// summary so the user knows which photos didn't make it.
    private func handlePhotosPick(_ items: [PhotosPickerItem]) async {
        guard !items.isEmpty else { return }
        isProcessingPhotos = true
        defer { isProcessingPhotos = false }

        var picked: [PickedFile] = []
        var failures: Int = 0

        for (index, item) in items.enumerated() {
            do {
                let utType = item.supportedContentTypes.first
                let fileExt = utType?.preferredFilenameExtension ?? "jpg"
                let mime = utType?.preferredMIMEType ?? "image/jpeg"

                guard let data = try await item.loadTransferable(type: Data.self) else {
                    failures += 1
                    continue
                }

                let timestamp = ISO8601DateFormatter().string(from: Date())
                    .replacingOccurrences(of: ":", with: "-")
                // Suffix with the index so a multi-pick batch doesn't
                // collide on the same second.
                let fileName = "Photo-\(timestamp)-\(index + 1).\(fileExt)"

                let file = try PickedFileFactory.writeData(
                    data,
                    fileName: fileName,
                    mimeType: mime
                )
                picked.append(file)
            } catch {
                failures += 1
            }
        }

        // Queue everything that loaded successfully. We dismiss only
        // when *every* selected item made it through — otherwise the
        // sheet stays open so the partial-failure message is visible.
        if !picked.isEmpty {
            enqueue(files: picked, dismissAfter: failures == 0)
        }

        if failures > 0 {
            errorMessage = failures == 1
                ? "Couldn't read 1 photo from your selection."
                : "Couldn't read \(failures) photos from your selection."
        }
    }

    // MARK: - Upload kickoff

    /// Enqueues every picked file as its own task. `dismissAfter`
    /// controls whether to dismiss the sheet — callers pass `false`
    /// when there's a partial-failure message that the user still
    /// needs to see.
    private func startUploads(files: [PickedFile]) {
        enqueue(files: files, dismissAfter: true)
    }

    private func enqueue(files: [PickedFile], dismissAfter: Bool) {
        guard !files.isEmpty else { return }

        for file in files {
            coordinator.enqueue(
                fileURL: file.url,
                fileName: file.fileName,
                mimeType: file.mimeType,
                parentFolderId: parentFolderId
            )
        }
        HapticManager.shared.success()
        if dismissAfter { dismiss() }
    }

    // MARK: - Allowed file types
    //
    // Uses UTType.item so users aren't blocked from picking
    // unfamiliar formats. The backend validates supported MIME types
    // and surfaces a 400 if the upload is rejected.
    static let allowedFileTypes: [UTType] = [.item]
}

// MARK: - UploadOptionRow

/// Tappable row for one of the three upload sources. Uses a Button
/// for everything that is *not* a SwiftUI native PhotosPicker (which
/// has to wrap its trigger label inline).
private struct UploadOptionRow: View {
    let icon: String
    let title: String
    let subtitle: String
    let isProgress: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            UploadOptionRowContent(
                icon: icon,
                title: title,
                subtitle: subtitle,
                isProgress: isProgress
            )
        }
        .buttonStyle(.plain)
    }
}

/// Pure visual content of an upload option row. Extracted so the
/// `PhotosPicker` (which provides its own button shell) can render
/// the same body without nesting Buttons.
private struct UploadOptionRowContent: View {
    let icon: String
    let title: String
    let subtitle: String
    let isProgress: Bool

    var body: some View {
        HStack(spacing: Spacing.md) {
            Image(systemName: icon)
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(Color.mcAccent)
                .frame(width: 28)

            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.mcTextPrimary)

                Text(subtitle)
                    .font(.system(size: 13))
                    .foregroundStyle(Color.mcTextSecondary)
            }

            Spacer()

            if isProgress {
                ProgressView()
                    .controlSize(.small)
            } else {
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color.mcTextSecondary)
            }
        }
        .padding(.horizontal, Spacing.xl)
        .padding(.vertical, Spacing.lg)
        .contentShape(Rectangle())
    }
}

#Preview {
    UploadSheetView(parentFolderId: nil)
}
