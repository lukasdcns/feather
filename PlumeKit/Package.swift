// swift-tools-version: 5.9
import PackageDescription

// PlumeFFI.xcframework is built locally by scripts/build-xcframework.sh (not committed).
let package = Package(
	name: "PlumeKit",
	platforms: [
		.iOS(.v16),
	],
	products: [
		.library(name: "PlumeKit", targets: ["PlumeKit"]),
	],
	targets: [
		.binaryTarget(
			name: "PlumeFFI",
			path: "PlumeFFI.xcframework"
		),
		.target(
			name: "PlumeKit",
			dependencies: ["PlumeFFI"]
		),
	]
)
