# PlumeKit

Apple ID sign-in and provisioning for Feather, on top of `plume_core` from
[claration/Impactor](https://github.com/claration/Impactor) (MPL-2.0).

- `rust/`: the `plume_ffi` crate, a C API (JSON in, JSON out) over `plume_core`.
- `include/`: its C header and module map.
- `Sources/PlumeKit/`: the Swift API (`PlumeClient`).
- `scripts/build-xcframework.sh`: builds `PlumeFFI.xcframework` (not committed).

## Build

```bash
brew install rustup
./scripts/build-xcframework.sh
```

The library ships as a **dynamic** framework: Feather already links idevice as a
static Rust library, and two static Rust libraries clash on `_rust_eh_personality`.

## Test

```bash
cd rust && cargo test -- --ignored --nocapture
```

Signs in with a fake account: Apple must answer with an authentication error, which
proves the anisette + SRP path works.

## Usage

```swift
let client = try await PlumeClient.login(
	email: email, password: password,
	configDirectory: appSupport.appendingPathComponent("Plume")
) { request in
	.code(await askUserForCode(request))
}
let team = try await client.teams().first!
let result = try await client.provision(PlumeProvisionRequest(
	teamId: team.teamId,
	bundleId: "com.example.app.\(team.teamId)",
	appName: "Example",
	deviceUDID: udid, deviceName: "iPhone",
	outputDirectory: outputDir
))
// result.certificateURL (.p12, no password) + result.profileURL -> Feather certificates
```

## Known limits

- The anisette server is omnisette's default (`mac-ani.jkcoxson.com`), not configurable yet.
- No Mac Catalyst slice yet (Feather also builds for Catalyst).
- The device UDID must come from the caller (idevice lockdown, via the pairing file).
