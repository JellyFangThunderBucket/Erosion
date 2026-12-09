# Erosion architecture audit

The audit started at fork revision `418f45bc5d0439a4b15f8976941062745a964c03`. The repository contains a single SwiftUI iOS target with an Objective-C bridge and a folder-synchronized Xcode project. The target deploys to iOS 26.0. The upstream README lists support for iOS 27.0, including the branches used for the iOS 27 customization screens. There was no test target or Actions workflow in this revision.

| Area | Upstream behavior | CHROMATIK integration |
| --- | --- | --- |
| App startup | Launches the home screen, captures stdout, globally forces document pickers into copy mode and exits on unsupported OS versions in Release. Container discovery starts from the home view. | Launches the workspace on supported deployment OS versions. The workspace uses normal document-picker behavior. Existing container discovery is entered from the Erosion workspace. |
| Customization | `TweaksView` routes to dialer cache assets, PosterBoard collections, MobileGestalt, configuration settings and file operations. Upstream uses hardware, OS and container availability checks at different entry points. | Keeps the existing customization screens and settings together under Erosion Customization. Studio creates and validates portable dialer and wallpaper packages in app storage. |
| Device access | `Handlers/Global`, `Handlers/Tweaks`, and the Objective-C bridge contain upstream filesystem and system customization calls. | Dashboard reports the existing version gate and saved state. Explorer, Inspector, Studio, Tools, and local restore use ordinary file access and user-selected document scopes. |
| Browser | `FMRootView` and `FileBrowserView` enumerate upstream container locations and support edits. Text and plist readers can read an entire file on the UI path. | Explorer starts in the app container and can open authorized Files folders. Inspector uses bounded reads and independent parsing. The upstream browser remains in its own workspace. |
| Archives | The compression wrapper uses libarchive. Dialer themes use regional TelephonyUI PNG variants. PosterBoard uses `.tendies` packages with descriptors and contained resources. | Archive operations enforce path, entry type and size checks. Studio uses these checks before accepting packages. Existing upstream import entry points stay available. |
| Backups | MobileGestalt has an original cache workflow. Dialer and PosterBoard have feature-specific reset behavior. | The CHROMATIK history tracks app-owned Studio mutations. Upstream device operations keep their separate restoration and reset behavior. |
| Distribution | The script builds a device app, applies entitlements with `ldid` and zips a Payload directory. | The build keeps the Xcode project and stable app bundle identifier. CI builds an unsigned device IPA for signing through a sideloading workflow. |

## Workspace boundaries

- `Erosion/Chromatik/Workspace` owns navigation, appearance, device reporting and command search.
- `Erosion/Chromatik/Explorer` owns directory navigation, file bookmarks and recents. The Inspector receives a file URL and its optional authorized folder root.
- `Erosion/Chromatik/Inspector` owns the read-only preview model, parsing, comparisons and local export.
- `Erosion/Chromatik/Studio` owns editable designs and package compatibility. `Restoration` owns the app-local history and restore operations.
- `Erosion/Chromatik/Tools` owns offline transformations, file utilities and the redacted diagnostic log. Shared archive I/O also serves the original importers.
- `Erosion/Exploits`, `Erosion/Handlers`, and the bridge remain the Erosion integration. Existing attribution is in the repository license, component licenses, credits and acknowledgements.

A successful OS version check reports eligibility for the corresponding upstream route. Container configuration and locally stored wallpaper selections are reported separately from device application status. Physical-device validation still requires an iPhone on the requested OS version.
