import SwiftUI
import PhotosUI

// MARK: - EditProfileView
//
// Lets the user update their first name, last name, and profile
// picture via `PUT /api/profile` (multipart). The picture preview
// stays in sync with the user's pick — and respects the API's 100 KB
// cap by re-encoding through `ProfileImageProcessor` before sending.

struct EditProfileView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var firstName: String = ""
    @State private var lastName: String = ""
    @State private var photoSelection: PhotosPickerItem?
    @State private var pickedImage: UIImage?
    @State private var clearPhoto: Bool = false
    @State private var isSubmitting = false
    @State private var errorMessage: String?

    private var canSubmit: Bool {
        !firstName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !lastName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !isSubmitting &&
        hasChanges
    }

    private var hasChanges: Bool {
        let user = appState.currentUser
        let trimmedFirst = firstName.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedLast = lastName.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedFirst != user.firstName || trimmedLast != user.lastName {
            return true
        }
        if pickedImage != nil { return true }
        if clearPhoto { return true }
        return false
    }

    var body: some View {
        DetailScreen("Edit Profile") {
            ScrollView {
                VStack(spacing: Spacing.xl) {
                    photoSection
                    nameSection

                    if let errorMessage {
                        Text(errorMessage)
                            .font(.system(size: 13))
                            .foregroundStyle(Color.mcDestructive)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, Spacing.lg)
                    }

                    submitButton
                        .padding(.top, Spacing.sm)
                }
                .padding(.horizontal, Spacing.lg)
                .padding(.bottom, 120)
            }
        }
        .onAppear { hydrateFromAppState() }
        .onChange(of: photoSelection) { _, newItem in
            Task { await loadPickedImage(from: newItem) }
        }
    }

    // MARK: Sections

    private var photoSection: some View {
        VStack(spacing: Spacing.md) {
            ZStack(alignment: .bottomTrailing) {
                avatar
                    .frame(width: 96, height: 96)

                PhotosPicker(
                    selection: $photoSelection,
                    matching: .images,
                    photoLibrary: .shared()
                ) {
                    Image(systemName: "camera.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 32, height: 32)
                        .background(Circle().fill(Color.mcAccent))
                        .overlay(
                            Circle().stroke(Color.mcSurface, lineWidth: 2)
                        )
                }
                .accessibilityLabel("Change profile photo")
            }

            if pickedImage != nil || (appState.currentUser.profilePictureUrl != nil && !clearPhoto) {
                Button {
                    HapticManager.shared.light()
                    pickedImage = nil
                    photoSelection = nil
                    clearPhoto = true
                } label: {
                    Text("Remove photo")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Color.mcDestructive)
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, Spacing.lg)
    }

    @ViewBuilder
    private var avatar: some View {
        if let pickedImage {
            Image(uiImage: pickedImage)
                .resizable()
                .scaledToFill()
                .clipShape(Circle())
                .overlay(Circle().stroke(Color.mcDivider, lineWidth: 0.5))
        } else if !clearPhoto, let urlString = appState.currentUser.profilePictureUrl,
                  let url = URL(string: urlString) {
            AsyncImage(url: url) { phase in
                switch phase {
                case .success(let image):
                    image
                        .resizable()
                        .scaledToFill()
                case .failure, .empty:
                    placeholderAvatar
                @unknown default:
                    placeholderAvatar
                }
            }
            .clipShape(Circle())
            .overlay(Circle().stroke(Color.mcDivider, lineWidth: 0.5))
        } else {
            placeholderAvatar
        }
    }

    private var placeholderAvatar: some View {
        ZStack {
            Circle().fill(Color.mcSurface)
            Text(initials)
                .font(.system(size: 36, weight: .semibold))
                .foregroundStyle(Color.mcAccent)
        }
        .overlay(Circle().stroke(Color.mcDivider, lineWidth: 0.5))
    }

    private var initials: String {
        let f = firstName.first.map(String.init) ?? ""
        let l = lastName.first.map(String.init) ?? ""
        let combined = (f + l).uppercased()
        return combined.isEmpty ? "?" : combined
    }

    private var nameSection: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            ProfileTextField(
                label: "First Name",
                placeholder: "Jane",
                text: $firstName
            )
            ProfileTextField(
                label: "Last Name",
                placeholder: "Doe",
                text: $lastName
            )
        }
    }

    private var submitButton: some View {
        Button(action: submit) {
            HStack(spacing: Spacing.sm) {
                if isSubmitting {
                    ProgressView()
                        .progressViewStyle(.circular)
                        .tint(.white)
                } else {
                    Image(systemName: "checkmark")
                        .font(.system(size: 14, weight: .semibold))
                }
                Text(isSubmitting ? "Saving…" : "Save Changes")
                    .font(.system(size: 15, weight: .semibold))
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .frame(height: 48)
            .background(
                RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous)
                    .fill(canSubmit ? Color.mcAccent : Color.mcAccent.opacity(0.35))
            )
        }
        .disabled(!canSubmit)
        .pressAnimation()
    }

    // MARK: Actions

    private func hydrateFromAppState() {
        let user = appState.currentUser
        firstName = user.firstName
        lastName = user.lastName
    }

    private func loadPickedImage(from item: PhotosPickerItem?) async {
        guard let item else { return }
        do {
            if let data = try await item.loadTransferable(type: Data.self),
               let image = UIImage(data: data) {
                pickedImage = image
                clearPhoto = false
                errorMessage = nil
            }
        } catch {
            errorMessage = "Couldn't load that image. Try a different one."
        }
    }

    private func submit() {
        guard canSubmit else { return }
        HapticManager.shared.medium()
        isSubmitting = true
        errorMessage = nil

        let trimmedFirst = firstName.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedLast = lastName.trimmingCharacters(in: .whitespacesAndNewlines)

        Task {
            do {
                var imageData: Data?
                if let pickedImage {
                    imageData = try ProfileImageProcessor.encode(pickedImage)
                }

                try await ProfileService.shared.updateProfile(
                    firstName: trimmedFirst,
                    lastName: trimmedLast,
                    profileImage: imageData,
                    clearProfilePicture: clearPhoto && imageData == nil
                )
                await appState.refreshProfile()
                HapticManager.shared.success()
                dismiss()
            } catch {
                #if DEBUG
                print("[EditProfile] save failed — \(error.localizedDescription)")
                #endif
                errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
                HapticManager.shared.error()
                isSubmitting = false
            }
        }
    }
}

// MARK: - ProfileTextField

private struct ProfileTextField: View {
    let label: String
    let placeholder: String
    @Binding var text: String
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.mcTextSecondary)
                .kerning(0.5)
                .textCase(.uppercase)

            TextField(placeholder, text: $text)
                .font(.system(size: 16))
                .foregroundStyle(Color.mcTextPrimary)
                .tint(Color.mcAccent)
                .focused($isFocused)
                .padding(.horizontal, Spacing.md)
                .padding(.vertical, Spacing.sm + 2)
                .background(
                    RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous)
                        .fill(Color.mcSurface)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous)
                        .stroke(isFocused ? Color.mcAccent.opacity(0.5) : Color.mcDivider.opacity(0.6),
                                lineWidth: isFocused ? 1.0 : 0.6)
                )
                .animation(.easeInOut(duration: 0.18), value: isFocused)
        }
    }
}

#Preview {
    NavigationStack {
        EditProfileView()
            .environmentObject(AppState())
    }
}
