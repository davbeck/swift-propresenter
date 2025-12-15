// swift-tools-version: 6.0
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
	name: "ProPresenter",
	platforms: [.macOS(.v15)],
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
			plugins: [
			]
		),
		.testTarget(
			name: "ProPresenterTests",
			dependencies: ["ProPresenter"]
		),
	]
)
