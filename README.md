# MicrolifeKit

Import measurements from a Microlife BP A200 AFIB over USB. The macOS app keeps a local archive with profiles, duplicate prevention, charts and CSV export. The command-line tool prints a read-only snapshot. Both build from source without third-party dependencies.

**Hardware coverage** is limited to [one tested revision](docs/development/testing.md) with a Prolific `067b:2330` HID bridge. Other products share that USB ID. Verify the physical monitor before use. This independent project is unaffiliated with Microlife. Device indicators are shown without clinical interpretation.

## Native macOS app

Use macOS 15 or later with Xcode installed. Clone the repository and open the included project.

```sh
git clone https://github.com/sadreactonly/microlife-kit.git
cd microlife-kit
open Apps/macOS/Microlife.xcodeproj
```

Select **Microlife** and **My Mac**, then press **Command-R**. No developer account, signing certificate or XcodeGen installation is required. Follow the [macOS guide](docs/guides/macos.md) for updates and terminal builds.

Close other readers, connect the switched-off monitor with a Mini-B data cable and press **Command-I** to [review the import](docs/guides/macos.md#usb-detection-and-import-review). Reuse the same saved monitor for everyone sharing it. [Clock sync](docs/guides/macos.md#manual-clock-sync) requires separate confirmation. Imports leave the monitor's clock and stored readings untouched.

## Command-line reader

On macOS 13 or later with Swift 5.9 or later, run `swift run microlife read` from the checkout. The terminal displays private measurements. See the [CLI guide](docs/guides/cli.md) for setup, offline decoding, AFIB labels and troubleshooting.

## Documentation

- [Documentation index](docs/README.md)
- [Swift packages and integration](docs/development/swift.md)
- [Testing and compatibility](docs/development/testing.md)
- [Contributing and reporting issues](CONTRIBUTING.md)

Keep personal readings, exported files, device IDs and USB captures out of issues and commits. [CSV exports](docs/guides/macos.md#export-measurements) are unencrypted.

## License

MicrolifeKit is available under the [MIT License](LICENSE).
