// swift-tools-version: 6.2
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
	name: "ProPresenter",
	platforms: [.macOS(.v26)],
	products: [
		.library(
			name: "ProPresenter",
			targets: ["ProPresenter"]
		),
	],
	dependencies: [
	],
	targets: [
		.target(
			name: "ProPresenter",
			dependencies: [
			],
			swiftSettings: [
				.enableUpcomingFeature("InternalImportsByDefault"),
				.enableUpcomingFeature("MemberImportVisibility"),
				.enableUpcomingFeature("InferIsolatedConformances"),
				.enableUpcomingFeature("NonisolatedNonsendingByDefault"),
			],
			plugins: [
			]
		),
		.testTarget(
			name: "ProPresenterTests",
			dependencies: ["ProPresenter"]
		),
	]
)
