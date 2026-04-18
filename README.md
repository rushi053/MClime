# McLime iOS App

Enterprise document processing and semantic search — native iOS client.

## What is McLime?

McLime is a platform where users upload documents (PDF, Word, Excel, images), the system extracts and semantically indexes their content using AI, and users can search and ask questions using natural language.

This iOS app is the native mobile interface for that platform.

---

## Development Status

| Phase | Status | Description |
|-------|--------|-------------|
| Phase 1 | ✅ Complete | UI structure, navigation, all screens with placeholder data |
| Phase 2 | ⏳ Pending | API integration (search, upload, Q&A) |
| Phase 3 | ⏳ Pending | Polish, App Store submission |

---

## Getting Started

### Requirements

- Xcode 16+ (uses `PBXFileSystemSynchronizedRootGroup` — no manual file registration needed)
- iOS 18.6+ deployment target
- Swift 5.0 / SwiftUI

### Running the App

1. Open `Mclime.xcodeproj` in Xcode
2. Select your target device or simulator (iPhone 16 recommended)
3. Press `Cmd+R` to build and run
4. No dependencies — pure SwiftUI, no external packages

---

## Project Structure

```
Mclime/
├── MclimeApp.swift              # App entry point, injects AppState
├── ContentView.swift            # Root ZStack: screens + floating tab bar
│
├── Screens/
│   ├── Search/
│   │   ├── SearchView.swift         # Main search screen
│   │   ├── SearchViewModel.swift    # Debounced search, recent searches
│   │   └── SearchDetailView.swift   # Document detail/preview
│   ├── Drive/
│   │   ├── DriveView.swift          # File list, storage card
│   │   ├── DriveViewModel.swift     # File operations, delete, refresh
│   │   ├── UploadSheetView.swift    # Upload modal (Phase 2 placeholder)
│   │   └── TrashView.swift          # Deleted files, restore/purge
│   └── Settings/
│       ├── SettingsView.swift       # Account, appearance, storage, about
│       ├── SettingsViewModel.swift  # API key masking, cache clear
│       └── SettingsDetailViews.swift # Privacy, Terms, Feedback, Version
│
├── Models/
│   ├── Document.swift           # File model + FileType enum + placeholder data
│   ├── SearchResult.swift       # Search result + filter enum
│   ├── User.swift               # User profile + storage
│   └── AppState.swift           # Global @EnvironmentObject (tab, user, docs)
│
├── Services/
│   ├── APIService.swift         # Phase 2 stub — all methods return placeholder data
│   ├── StorageService.swift     # UserDefaults: recent searches, cache
│   └── HapticManager.swift      # Centralised haptic feedback
│
├── Components/
│   ├── CustomTabBar.swift       # Floating pill-style tab bar
│   ├── LoadingSkeletons.swift   # Shimmer skeleton blocks
│   ├── EmptyStates.swift        # No-data messaging
│   ├── Buttons.swift            # MCPrimaryButton, MCSecondaryButton, etc.
│   ├── Cards.swift              # DocumentCard, SearchResultCard, FileTypeIcon
│   └── TextFields.swift         # MCSearchField, MCFilterPicker, FilterChip
│
└── Utils/
    ├── Colors.swift             # Color token extensions (references xcassets)
    ├── Fonts.swift              # Typography: mcHeadline, mcBody, etc.
    ├── Extensions.swift         # View+shimmer, Date+relativeString, Int64+fileSize
    └── Helpers.swift            # Spacing, CornerRadius, TabSelection, AppError
```

---

## Architecture

**MVVM + single AppState**

- Each screen has a `ViewModel` (`@MainActor final class ... ObservableObject`)
- `AppState` is the app-wide source of truth, injected via `@EnvironmentObject`
- Services are singletons accessed by ViewModels
- Views are kept thin — display only, no business logic

**Navigation**

- Each tab has its own `NavigationStack` (iOS 16+)
- Tab switching is handled by `AppState.selectedTab` (not TabView)
- Custom floating tab bar replaces the native `TabView` tab bar

**State Management**

```
MclimeApp
  └── AppState (@EnvironmentObject)
       ├── ContentView
       │    ├── SearchView → SearchViewModel (@StateObject)
       │    ├── DriveView  → DriveViewModel (@State + ObservedObject)
       │    └── SettingsView → SettingsViewModel (@StateObject)
       └── (tabs read/write AppState.selectedTab, documents, etc.)
```

---

## Design System

### Colors (system light/dark adaptive)

| Token | Dark Mode | Light Mode | Usage |
|-------|-----------|------------|-------|
| `mcPrimary` | `#00FF88` | `#00FF88` | CTAs, active states, success |
| `mcSecondary` | `#00DDFF` | `#00DDFF` | Secondary actions, info |
| `mcDestructive` | `#FF6B6B` | `#FF6B6B` | Delete, sign out |
| `mcBackground` | `#0F0F0F` | `#FFFFFF` | Main screen background |
| `mcSurface` | `#1A1A1A` | `#F4F4F4` | Cards, list rows |
| `mcTextPrimary` | `#E4E4E7` | `#18181B` | Primary text |
| `mcTextSecondary` | `#A1A1A6` | `#A1A1A6` | Secondary text, placeholders |
| `mcDivider` | `#27272A` | `#E0E0E0` | Borders, separators |

### Typography

| Token | Size | Weight | Usage |
|-------|------|--------|-------|
| `mcHeadline` | 28pt | Bold | Page titles |
| `mcSubheading` | 18pt | Semibold | Section headers |
| `mcBody` | 16pt | Regular | Main content |
| `mcBodyMedium` | 16pt | Medium | Emphasis, buttons |
| `mcCaption` | 13pt | Regular | Metadata, subtitles |
| `mcCaptionSmall` | 12pt | Regular | Fine print, badges |
| `mcLabel` | 11pt | Medium | ALL CAPS section labels |

### Spacing (from `Helpers.swift`)

`xs=4, sm=8, md=12, base=16, lg=20, xl=24, xxl=32`

---

## Phase 2: API Integration

When connecting to the real McLime backend, replace stubs in `APIService.swift`:

### Endpoints

| Endpoint | Method | Usage |
|----------|--------|-------|
| `/api/v1/search` | POST | Search documents |
| `/api/v1/documents/metadata` | GET | List user documents |
| `/api/v1/upload-file` | POST (multipart) | Upload document |
| `/api/v1/documents/{id}` | DELETE | Delete document |
| `/api/v1/qa` | POST | Ask a question |

### Auth

All requests require: `X-API-KEY: <user.apiKey>` header

### What to wire up

1. `APIService.search(query:filter:)` — replace `SearchResult.mockResults` with real call
2. `APIService.fetchDocuments()` — replace `Document.placeholderData` with real call  
3. `APIService.deleteDocument(id:)` — uncomment in `DriveViewModel.deleteDocument`
4. `APIService.uploadDocument(name:data:)` — wire to `UploadSheetView`

---

## Key Decisions & Patterns

### Why @State DriveViewModel (not @StateObject)?

`DriveViewModel` needs `AppState` which is only available after the view is inserted into the hierarchy. We initialize it lazily in `onAppear` and hold it as `@State` to prevent recreation on re-renders.

### Why custom tab bar instead of TabView?

Full control over positioning, animation, and styling. The floating pill style can't be achieved with native `TabView`.

### Search-as-you-type with 300ms debounce

The search debounce is implemented manually using `Task.sleep` + task cancellation rather than Combine, keeping the code simple and Swift Concurrency native.

### Recent searches in UserDefaults

Persisted via `StorageService.shared` so they survive app restarts. Max 5 items, deduped on new additions.

---

## Testing

### Device targets
- iPhone SE (3rd gen) — smallest supported
- iPhone 16 — standard  
- iPhone 16 Pro Max — largest

### Accessibility
- All interactive elements have `.accessibilityLabel`
- VoiceOver-compatible navigation
- Dynamic Type support (all fonts use `Font.system(size:)`)
- Color is not the only signal (icons + text always accompany color cues)

---

## Contributing

1. Follow existing naming conventions (Views end in `View`, ViewModels in `ViewModel`)
2. Keep views under 300 lines — extract subviews
3. Use `HapticManager.shared` for all feedback
4. Add `TODO: Phase 2` comments where API calls will go
5. Update this README when adding new screens or patterns
