# Contributing to MicrolifeKit

Start with the [developer guide](docs/development/swift.md) and [USB protocol notes](docs/protocol/usb.md). The decoder and CLI tests run without a monitor. Contributions are covered by the [MIT License](LICENSE).

## Prepare a source-only contribution

Keep shared Xcode projects and schemes buildable from a clean checkout. Review the staged diff for local signing teams, provisioning settings, personal paths and device identifiers. Use synthetic fixtures. Exclude app bundles, installers, build logs, archives and signing material.

## Report a device or a problem

Include only the model and revision printed on the label, USB vendor and product IDs, operating system, Swift version, command name and a sanitized description of the result. Mention whether the monitor displayed three bars, whether the checksum passed and whether the fields agreed with the display. Describe differences by field name.

Keep identifiers and health data private. Omit serial numbers, readings, timestamps, profile information, raw frames, USB traces, screenshots and unedited terminal output. A binary capture may contain identifying data in its header even after you remove measurements. The repository ignores `*.bpframe` files, but that does not protect other names, screenshots or pasted text.

For a private security issue, contact the maintainer privately before publishing details. Never upload personal data to reproduce a bug.

## Change the reader

- Keep discovery, history imports and the CLI read-only. The existing [clock write](docs/protocol/clock.md) requires explicit user action and readback verification. Document the evidence for a new request and its expected response before testing on physical hardware. A shared bridge ID alone cannot establish compatibility.
- Keep protocol logic in MicrolifeKit and platform-specific handles and permissions in a transport target. Preserve record order, repeated readings and unknown markers.
- Use synthetic fixtures. Include boundary cases and at least one malformed input for a new format. Keep hardware tests separate from the default suite.
- Update the compatibility notes with what was observed, what was inferred from another implementation and what remains unverified. Cite the source and check reuse terms. Keep vendor binaries and proprietary source out of the repository.

## Before submitting

Run the [package checks](docs/development/swift.md#validation) and, for app changes, the [macOS tests](docs/development/swift.md#run-the-macos-tests). Review the complete change, including new files, for accidental data and build outputs. Describe the behavior change, checks run, platforms tested and any limitations. If you used a monitor, summarize the outcome without including the measurements.
