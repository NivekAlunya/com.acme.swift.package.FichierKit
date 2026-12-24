# FichierKit

**FichierKit** is the shared cross-platform Swift 6 core library powering **Fichier** (iOS, iPadOS, and tvOS). It provides unified media source abstractions (`MediaSource`), actor-isolated SMB2/SMB3 networking and Bonjour discovery, memory-bounded image and video thumbnailing, loopback HTTP byte-range streaming, and dual-engine video playback abstractions (`PlayerEngine`) across Apple `AVFoundation` and VideoLAN `VLCKit`.

Built cleanly in **Swift 6** language mode and structured around **Pure Swift Concurrency**, *FichierKit* enables responsive browsing and direct on-the-fly streaming of remote network media without staging full downloads to device storage.

---

## 🌟 Key Features

### 📡 Networking, SMB Discovery & Credentials
- **Serialized SMB2/SMB3 Client (`AMSMB2Client`)**: Actor-isolated wrapper around `AMSMB2` (`libsmb2`) conforming to [`SMBClientProtocol`](Sources/FichierKit/Protocols/SMBClientProtocol.swift), serializing socket operations via a concurrency permit limiter (`maxConcurrent: 1`) with automatic reconnect recovery and retry backoff on directory listings, full-prefix reads, and streaming byte-range reads.
- **Bonjour / mDNS Discovery (`SMBHostDiscovery`)**: `@Observable @MainActor` scanner implementing `SMBHostDiscoveryProtocol` using Apple's `Network` framework (`NWBrowser`) to discover `_smb._tcp` services on `local.` and resolve IPv4 addresses while preserving stable focus identifiers (`DiscoveredHost`).
- **Pre-Save Connection Validation (`DefaultSMBConnectionValidator`)**: Validates host formatting, authenticates credentials, and verifies accessible non-hidden shares prior to persisting server configurations.
- **Secure Credential & Server Persistence (`SMBPasswordStore`, `DefaultSMBServerStore`)**: Stores SMB credentials securely in the Apple Keychain (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`, with an isolated in-memory fallback for unsigned simulator/test targets) alongside server metadata in `UserDefaults`.

### 📁 Media Sources, Browsing & Preferences
- **Unified Media Source Protocol (`MediaSource`)**: Common asynchronous paginated interface (`fetchItems(in:sortBy:order:page:pageSize:)`) implemented by both:
  - **`PhotosMediaSource`**: PhotoKit smart albums (*Recents*, *Favorites*, *Videos*, *Screenshots*), user albums, and album assets with grid layout preference and date/name sorting.
  - **`SharesMediaSource`**: Remote SMB server shares and directory trees keeping folders sorted ahead of files across `.name` (Filename), `.date`, `.size`, and `.type` sort keys.
- **Source Resolution Cache (`DefaultMediaSourceResolver`)**: Resolves `"photos"` and persisted SMB server IDs into active `MediaSource` / `SMBClientProtocol` instances, with clean teardown (`invalidateSource(id:)`) on edit or removal.
- **86 Supported Media Extensions (`SupportedMediaTypes`)** (`85` on tvOS):
  - **28 Image Formats**: Standard raster, animated, and high-efficiency formats (`jpg`, `jpeg`, `jpe`, `jif`, `jfif`, `png`, `heic`, `heif`, `webp`, `avif`, `gif`, `tiff`, `tif`, `bmp`, `ico`, `jp2`, `j2k`, `jpf`, `jpx`) plus Camera RAW (`cr2`, `cr3`, `nef`, `arw`, `dng`, `orf`, `rw2`, `pef`, `raf`).
  - **4 Native Video Formats (`AVPlayerEngine`)**: `mp4`, `mov`, `m4v`, `3gp`.
  - **20 Extended Video Formats (`TVVLCPlayerEngine`)**: `mkv`, `avi`, `webm`, `flv`, `f4v`, `wmv`, `asf`, `ts`, `m2ts`, `mts`, `m2v`, `mpg`, `mpeg`, `vob`, `ogv`, `rm`, `mxf`, `wtv`, `hevc`, `mjpeg`, with MIME resolution via `SupportedMediaTypes.mimeType(for:)`.
  - **12 Native Audio Formats**: `mp3`, `m4a`, `aac`, `wav`, `aiff`, `aif`, `caf`, `alac`, `flac`, `mp2`, `ac3`, `eac3`.
  - **21 Extended Audio Formats**: `ogg`, `oga`, `opus`, `wma`, `ape`, `wv`, `mpc`, `spx`, `amr`, `mid`, `midi`, `mod`, `xm`, `it`, `s3m`, `ra`, `dts`, `tta`, `mka`, `dsf`, `dff`.
  - **1 Document Format (non-tvOS)**: `pdf`.
- **Per-Source Preference Stores**: Actor-isolated `UserDefaults` stores for per-source sorting (`DefaultMediaSortPreferenceStore`), grid/list view layout (`DefaultMediaLayoutPreferenceStore`), and slideshow settings (`DefaultSlideshowSettingsStore` defaulting to a `4.0s` interval and `.slide` transition).

### 🌐 Localization & String Catalog
- **Native Package String Catalog (`Localizable.xcstrings`)**: Embedded resource catalog configured with `defaultLocalization: "en"` in `Package.swift` providing complete translations across **11 languages** (`en`, `fr`, `de`, `es`, `it`, `ja`, `nl`, `pl`, `pt-PT`, `zh-Hans`, `zh-Hant`).
- **Type-Safe `LocalizedStringResource` Symbols**: Model descriptions and playback fallback strings resolve directly against `Bundle.module` via compiler-generated symbols:
  - **`SMBError`**: Localized error descriptions (`.smbErrorUnreachable`, `.smbErrorBadCredentials`, `.smbErrorTimeout`, `.smbErrorNoShares`, `.smbErrorShareNotFound`).
  - **`MediaSortKey`**: Localized display titles (`.sortKeyFilename`, `.sortKeyDate`, `.sortKeySize`, `.sortKeyType`).
  - **Playback Stream Fallbacks**: Localized fallback labels for unlabelled chapters (`.playerFallbackChapter`), audio tracks (`.playerFallbackAudioTrack`), and subtitle tracks (`.playerFallbackSubtitleTrack`, using accurate German `"Untertitelspur"` terminology).
  - **Slideshow Transitions**: Localized animation titles for `.slideshowTransitionFade` and `.slideshowTransitionSlide`.

### 📸 Image & Video Thumbnail Pipeline
- **Memory-Bounded SMB Image Loading (`SMBImageLoader`)**: Decodes and downsamples remote and local images via `ImageIO` (`CGImageSourceCreateThumbnailAtIndex`) into bounded `NSCache` tiers (`48 MB` / `120` thumbnails, `96 MB` / `8` 4K full-screen images up to `3840px`) without disk writes, respecting tvOS storage limits.
- **Dual-Backend Video Thumbnailing (`SMBVideoThumbnailLoader`)**:
  - **Native Videos**: Uses `AVAssetImageGenerator` directly over custom `smbstream://` URLs (`SMBAVAssetResourceLoaderDelegate`) or local file URLs with timeout racing.
  - **Extended Containers & Seek Previews**: Uses serialized LibVLC extraction (`VLCVideoThumbnailActor`, `VLCVideoThumbnailSession`) over `SMBStreamingServer` loopback HTTP URLs, supporting both relative timeline positions (`snapshotPosition`) and explicit timestamps (`snapshotTimeSeconds`).
  - **Concurrency & Scroll Protection**: Debounces rapid scroll requests (`50ms`), isolates SMB and local extraction behind FIFO `SMBVideoThumbnailLimiter` actors (`maxConcurrent: 1` for SMB, `2` for local), and shares a `560px` canonical master dimension (`standardMaxDimension`) across list rows and grid cards.
- **PhotoKit Asset Loaders (`PhotoThumbnailLoader`, `PhotoFullImageLoader`, `PhotoVideoLoader`)**: Asynchronous `PHCachingImageManager` loaders with cooperative task cancellation, video poster frame fallbacks, and automatic cleanup of temporary exported Slow-Mo / multi-segment `.mov` compositions (`> 30` minutes).

```mermaid
flowchart LR
    Request["Thumbnail Request"] --> Cache{"Bounded NSCache<br/>SMBImageLoader / SMBVideoThumbnailLoader"}
    Cache -->|"Hit"| Render["Return Cached UIImage"]
    Cache -->|Miss| Throttle["SMBVideoThumbnailLimiter<br/>FIFO Permit (SMB: 1, Local: 2)"]
    Throttle --> Kind{"Media & Source Type"}
    Kind -->|"SMB Image"| ImageFetch["AMSMB2Client.readFileData<br/>ImageIO Downsample"]
    Kind -->|"Native Video"| NativeThumb["AVAssetImageGenerator<br/>(smbstream:// or file://)"]
    Kind -->|"Extended Video"| Loopback["SMBStreamingServer (127.0.0.1)<br/>+ VLCVideoThumbnailActor"]
    ImageFetch --> Store["Store in NSCache (560px canonical)"] --> Render
    NativeThumb --> Store
    Loopback --> Store
```

### 🎬 Dual-Engine Video Playback & Streaming
- **Unified Playback Protocol (`PlayerEngine`)**: `@MainActor` protocol unifying play/pause, seeking with explicit `PlayerSeekPrecision` (`.automatic`, `.exact`, `.fast`), playlist stepping, audio/subtitle track selection (`PlayerAudioTrack`, `PlayerSubtitleTrack`), embedded chapter discovery (`PlayerChapter`), and decoder teardown (`tearDown()`).
- **Native Engine (`AVPlayerEngine`)**: Wraps Apple's `AVPlayer` with `0.25s` periodic time observation, KVO `timeControlStatus` state mapping (`PlayerPlaybackState`), async `AVMediaSelectionGroup` track & localized chapter loading, and adaptive seek tolerance (`>= 5s`: `.positiveInfinity`, `>= 1s`: `0.5s`, `< 1s`: `.zero`).
- **Extended Engine (`TVVLCPlayerEngine`)**: Wraps VideoLAN's `VLCKit` (`VLCMediaPlayer`) for non-native containers and codecs, attaching a dedicated `UIView` render drawable (`renderView`), queuing seeks until `isSeekable`, reporting buffering transitions, and discovering LibVLC audio, subtitle, and title chapter streams.
- **Loopback HTTP Byte-Range Server (`SMBStreamingServer`)**: Pure Swift 6 `NWListener` on `127.0.0.1` handling `HEAD`, `206 Partial Content` (`HTTPRangeParser`, up to `2 MB` chunks), and `200 OK` full-body streaming (`512 KB` chunks) without temporary disk caching.
- **Custom AVFoundation Byte-Range Delegate (`SMBAVAssetResourceLoaderDelegate`)**: Serves `smbstream://` byte-range requests in `256 KB` chunks via `AMSMB2Client` and tracks in-flight requests through `SMBResourceLoadingTaskTracker` to cancel stale SMB reads immediately on scrub or teardown.
- **Playback Resume Store (`VideoPlaybackStore`)**: Actor-isolated / serialized resume position persistence ignoring early positions (`< 10s`) and automatically clearing progress near completion (within `15s` of duration).

---

## 🏗️ Architecture & Code Organization

The package adheres to two strict structural principles:
1. **One Definition (`class`, `struct`, `enum`, `actor`, `protocol`) = One File**: **188 Swift files** (**142** library source files across `Diagnostics`, `Logging`, `Models`, `Navigation`, `Protocols`, `Sources`, `Storage`, and `Theme` + **46** test, mock, and fixture files under `Tests/FichierKitTests/`).
2. **Pure Swift Concurrency**: Built on `Swift 6` strict concurrency (`actor`, `@MainActor`, `Sendable`, `async/await`, structured `TaskGroup`) with minimal `Sendable` isolation bridges where Apple's C/Obj-C APIs require dispatch queues (`NWBrowser`, `NWConnection`, `AVAssetResourceLoader`).

### Directory Structure

```
com.acme.swift.package.FichierKit/
│
├── Package.swift                                  # Swift 6.2 package manifest (iOS 18+, tvOS 18+)
├── Package.resolved                               # Pinned AMSMB2 & VLCKit dependencies
│
├── Sources/
│   └── FichierKit/
│       ├── Diagnostics/                           # 2 crash reporting & store files
│       ├── Logging/                               # 1 structured logging utility (FichierKitLog)
│       ├── Models/                                # 42 Sendable domain, state & sorting models
│       ├── Navigation/                            # 2 cross-platform NavigationRouter & breadcrumb types
│       ├── Protocols/                             # 14 Sendable service, cache, & engine abstractions
│       ├── Storage/                               # 72 files, grouped into scoped subfolders:
│       │   ├── Cache/                             #   7  disk cache manager (thumbnails, videos, documents), disk actor, memory cache, prefetch
│       │   ├── Concurrency/                       #   2  AtomicCancellationFlag (cancellation bridge for libsmb2/PhotoKit callbacks), progress throttler
│       │   ├── Credentials/                       #   4  SMBPasswordStore (Keychain) + backend protocol for isolated tests
│       │   ├── Images/                            #   2  animated image decoder, UIImage memory cost
│       │   ├── LocalFolder/                       #   2  local folder media source & file operations
│       │   ├── MediaDetail/                       #   5  duration / resolution / page-count store, disk persistence, task de-duplication, EXIF
│       │   ├── Photos/                            #   6  PhotoKit media source, thumbnail, full-image & video loaders, library saver
│       │   ├── Playback/                          #  10  VideoPlaybackStore, AVFoundation & VLCKit player engines, PiP adapters
│       │   ├── Preferences/                       #   7  UserDefaults stores (layout, sort, slideshow, SMB servers), favorites, locations
│       │   ├── SMB/                               #  18  AMSMB2 client, discovery, validator, Shares source, image loader, resource loader, HTTP range parser
│       │   ├── VideoThumbnails/                   #   8  SMB (AVFoundation) & VLC video thumbnail pipelines + limiter
│       │   └── DefaultMediaSourceResolver.swift   #  resolves sourceID to SMB, Photos, or LocalFolder media sources
│       └── Theme/                                 # 9 cross-platform theme palette & appearance mode types
│
└── Tests/
    └── FichierKitTests/                           # 46 Swift Testing files (218 @Test cases) + Mocks/ & fixtures
```

### Concurrency Architecture

```mermaid
flowchart TD
    subgraph MainActorContext["@MainActor Observation & Playback Layer"]
        PE_AV["AVPlayerEngine<br/>AVFoundation PlayerEngine"]
        PE_VLC["TVVLCPlayerEngine<br/>VLCKit PlayerEngine"]
        DISC["SMBHostDiscovery<br/>@Observable Bonjour Scanner"]
        VLC_SESS["VLCVideoThumbnailSession<br/>VLCMediaThumbnailer Bridge"]
    end

    subgraph ActorBoundaries["Actor-Isolated Workers & Stores"]
        A_RES["DefaultMediaSourceResolver"]
        A_SMB["AMSMB2Client<br/>Serialized AMSMB2 Wrapper"]
        A_SRV["SMBStreamingServer<br/>127.0.0.1 HTTP Range Server"]
        A_IMG["SMBImageLoader<br/>Bounded NSCache"]
        A_VTH["SMBVideoThumbnailLoader<br/>+ VLCVideoThumbnailActor"]
        A_LIM["SMBVideoThumbnailLimiter<br/>FIFO Permit Throttle"]
        A_PHT["PhotoThumbnailLoader /<br/>PhotoFullImageLoader / PhotoVideoLoader"]
        A_STR["DefaultSMBServerStore /<br/>SMBPasswordStore / Preference Stores"]
    end

    subgraph NativeFrameworks["OS & External C/Obj-C Layer"]
        C_SMB["AMSMB2 / libsmb2"]
        C_VLC["VLCKit / LibVLC"]
        C_AV["AVFoundation / ImageIO"]
        C_NET["Network (NWListener / NWBrowser)"]
        C_PH["PhotoKit / Keychain"]
    end

    PE_AV <--> C_AV
    PE_VLC <--> C_VLC
    DISC <--> C_NET
    VLC_SESS <--> C_VLC
    A_VTH <--> VLC_SESS

    A_RES <--> A_SMB
    A_RES <--> A_STR
    A_SMB <--> A_LIM
    A_SMB <--> C_SMB
    A_SRV <--> A_SMB
    A_SRV <--> C_NET
    A_IMG <--> A_RES
    A_IMG <--> C_AV
    A_VTH <--> A_LIM
    A_VTH <--> A_SRV
    A_PHT <--> C_PH
    A_STR <--> C_PH
```

### Dual-Engine Playback & Loopback Streaming

```mermaid
sequenceDiagram
    autonumber
    actor HostApp as Host App (FichierTV)
    participant Engine as PlayerEngine (AVPlayerEngine / TVVLCPlayerEngine)
    participant Stream as SMBStreamingServer / Resource Loader
    participant SMB as AMSMB2Client

    alt Native Container (.mp4, .mov, .m4v, .3gp)
        HostApp->>Engine: AVPlayerEngine.load(url)
        Engine->>Stream: SMBAVAssetResourceLoaderDelegate (smbstream, 256 KB chunks)
    else Extended Container (.mkv, .avi, .webm, etc.)
        HostApp->>Stream: SMBStreamingServer.start() -> loopback HTTP URL
        HostApp->>Engine: TVVLCPlayerEngine.load(url)
        Engine->>Stream: HTTP GET / HEAD + byte Range request (up to 2 MB)
    end

    Stream->>SMB: readMediaRange(share, path, offset, length)
    SMB-->>Stream: Return byte range Data
    Stream-->>Engine: Deliver bytes (206 Partial Content / dataRequest.respond)

    HostApp->>Engine: seek(to seconds, precision .fast / .automatic / .exact)
    HostApp->>Engine: selectAudioTrack / selectSubtitleTrack
    HostApp->>Engine: tearDown()
    HostApp->>Stream: stop() / cancelAll()
```

---

## 📦 Dependencies & Requirements

### Platform Requirements
- **iOS 18.0+** / **tvOS 18.0+** / **macOS 15.0+**
- **Swift 6.0** language mode (`swift-tools-version: 6.2`)

### External & Local Dependencies
- **Wappn** (`../com.acme.ios.package.Wappn`): Local logging and shared utilities package.
- **[AMSMB2](https://github.com/amosavian/AMSMB2.git)** (`>= 4.0.3`):
  Swift wrapper around `libsmb2`, providing SMB2 and SMB3 client connectivity over TCP port 445.
- **[VLCKit](https://github.com/videolan/vlckit.git)** (`exact: 4.0.0-a25`):
  VideoLAN LibVLC framework powering extended container decoding (`TVVLCPlayerEngine`) and keyframe thumbnail extraction (`VLCVideoThumbnailActor`).

### Apple Native Frameworks
- `Foundation`: Value types, URLs, `UserDefaults` storage, and localization formatting.
- `Network`: `NWBrowser` for Bonjour SMB discovery and `NWListener` / `NWConnection` for loopback HTTP range streaming.
- `AVFoundation`: `AVPlayer`, `AVURLAsset`, `AVAssetResourceLoaderDelegate`, `AVAssetImageGenerator`, and `AVAssetExportSession`.
- `Photos`: `PHAsset`, `PHAssetCollection`, and `PHCachingImageManager` for album/asset browsing and loading.
- `ImageIO` & `UniformTypeIdentifiers`: Downsampled image decoding and MIME/`UTType` resolution.
- `Security`: Keychain Services API (`SecItemCopyMatching`, `SecItemAdd`, `SecItemUpdate`, `SecItemDelete`) for credential storage.
- `CoreVideo`: Test fixture video frame synthesis (`CVPixelBuffer`).
- `UIKit`, `Observation`, & `OSLog`: UIKit render surfaces/`UIImage` types, `@Observable` discovery state, and structured logging.

### Host App Privacy & Entitlements (`Info.plist`)
Host applications integrating `FichierKit` features should declare:
- `NSLocalNetworkUsageDescription`: Explains local network access when using `SMBHostDiscovery` or `AMSMB2Client`.
- `NSBonjourServices`: Declares `_smb._tcp` when scanning via `SMBHostDiscovery`.
- `NSPhotoLibraryUsageDescription`: Required when accessing PhotoKit albums and assets through `PhotosMediaSource` or `Photo*Loader` actors.

---

## 🛠️ Integration, Building & Testing

1. Add **FichierKit** as a local or remote Swift Package dependency in `Package.swift` or Xcode:
   ```swift
   dependencies: [
       .package(url: "https://github.com/NivekAlunya/com.acme.swift.package.FichierKit.git", branch: "main")
   ]
   ```
   *(For local workspace development alongside **Fichier**, `fichier.xcodeproj` references `../library/com.acme.swift.package.FichierKit` directly.)*
2. Import the module where needed:
   ```swift
   import FichierKit
   ```
3. Run the unit test suite (**193 Swift Testing `@Test` cases across 42 test/mock files** under `Tests/FichierKitTests/`) against an iOS or tvOS Simulator:
   ```bash
   xcodebuild test -scheme FichierKit -destination "platform=tvOS Simulator,name=Apple TV 4K (3rd generation)"
   ```
