# CHROMATIK

**iOS Customization Studio**

CHROMATIK is a native SwiftUI workspace based on Erosion. It brings offline theme creation, file inspection and developer utilities together with Erosion’s existing device customization screens.

| Section | What you can do |
| --- | --- |
| Dashboard | Review device and volume information, local collections, recent files and Studio activity. |
| Explorer | Browse app documents or a folder granted through Files. Inspect metadata, bookmark items and open files in Inspector. |
| Studio | Design a dialer, exchange ZIP themes and organize supported PosterBoard packages. |
| Inspector | Open source, structured data, images, SQLite databases and binary files in a read-only workspace. |
| Tools | Run offline conversions, validate archives, verify SHA-256 checksums and view redacted logs. |

Open the command palette from the top bar or with **⌘K**. Settings contains the appearance picker, Backup & Restore, acknowledgements and Erosion Customization.

## Device compatibility

The app target deploys to iOS 26.0 and includes the iOS 27.0 / iPhone18,2 configuration. Erosion Customization retains upstream device and version restrictions. The Dashboard indicates the upstream OS gate and whether the two container settings are populated. Use Erosion Customization to check device-specific operations.

The upstream project lists iOS/iPadOS 26.0–26.7.3 with limited functionality, 27.0–27.2.1, and 27.3 beta 1 (24C5037i). Use Studio to create and validate packages locally. Use the existing Erosion Dialer Themer or PosterBoard screen to apply a compatible package on a supported device.

Backup & Restore manages revisions of CHROMATIK’s app-owned Studio assets. Device customization retains its original reset and backup options. Back up your device before using system customization.

## Build and development

- [Build, test and sideload](docs/BUILD.md)
- [Repository audit and architecture](docs/ARCHITECTURE.md)
- [GNU General Public License](LICENSE)
- [Upstream Erosion](https://github.com/jailbreakdotparty/Erosion)

### Credits
- [lunginspector](https://github.com/lunginspector) - Primary developer and maintainer.
- [forcequit](https://github.com/forcequitOS) - worse_query sandbox escape and container enumeration strategy.
- [0xjohnny](https://github.com/0xjohnnydev) - worse_query sandbox escape.
- [Skadz](https://github.com/skadz108) - Exploit implementation, backend functions, and project maintainer.
- [rooootdev](https://github.com/rooootdev) - Various backend components.
- [neonmodder123](https://github.com/neonmodder123) - Developed WebView respring method.
