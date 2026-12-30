require "spec_helper"

describe Bibliothecary::Parsers::SwiftPM do
  it "has a platform name" do
    expect(described_class.platform_name).to eq("swiftpm")
  end

  it "parses dependencies from Package.swift" do
    expect(described_class.analyse_contents("Package.swift", load_fixture("Package.swift"))).to eq({
      platform: "swiftpm",
      path: "Package.swift",
      dependencies: [
        Bibliothecary::Dependency.new(platform: "swiftpm", name: "github.com/qutheory/vapor", requirement: "0.12.0 - 0.12.9223372036854775807", type: "runtime", source: "Package.swift"),
        Bibliothecary::Dependency.new(platform: "swiftpm", name: "github.com/czechboy0/Tasks", requirement: "0.2.0 - 0.2.9223372036854775807", type: "runtime", source: "Package.swift"),
        Bibliothecary::Dependency.new(platform: "swiftpm", name: "github.com/czechboy0/Environment", requirement: "0.4.0 - 0.4.9223372036854775807", type: "runtime", source: "Package.swift"),
      ],
      kind: "manifest",
      project_name: nil,
      success: true,
    })
  end

  it "parses dependencies declared with half-open version ranges" do
    package_swift = <<~SWIFT
      // swift-tools-version:5.9
      import PackageDescription
      let package = Package(
        name: "DemoApp",
        dependencies: [
          .package(url: "https://github.com/apple/swift-nio.git", "2.0.0"..<"3.0.0")
        ]
      )
    SWIFT

    dependencies = described_class.parse_package_swift(package_swift).dependencies

    expect(dependencies.map { |dependency| [dependency.name, dependency.requirement] }).to eq([
      ["github.com/apple/swift-nio", ">= 2.0.0, < 3.0.0"],
    ])
  end

  it "keeps upper bounds and exact requirements in Swift package declarations" do
    manifest = <<~SWIFT
      let package = Package(name: "Demo", dependencies: [
        .package(url: "https://example.org/one", from: "0.2.1"),
        .package(url: "https://example.org/two", .upToNextMinor(from: "2.3.4")),
        .package(url: "https://example.org/three", "1.2.3"..."2.0.0"),
        .package(url: "https://example.org/four", exact: "1.1.0"),
        .package(name: "Five", url: "https://example.org/five", .upToNextMajor(from: "1.0.0-beta.1"))
      ])
    SWIFT

    deps = described_class.analyse_contents("Package.swift", manifest)[:dependencies]
    expect(deps.to_h { |dep| [dep.name, dep.requirement] }).to eq({
      "example.org/one" => ">= 0.2.1, < 1.0.0",
      "example.org/two" => ">= 2.3.4, < 2.4.0",
      "example.org/three" => ">= 1.2.3, <= 2.0.0",
      "example.org/four" => "= 1.1.0",
      "example.org/five" => ">= 1.0.0-beta.1, < 2.0.0",
    })
  end

  it "accepts block comments between Swift package arguments" do
    manifest = <<~SWIFT
      let package = Package(name: "Demo", dependencies: [
        .package(url: "https://example.org/one", /* compatibility */ from: "1.2.3"),
        .package(url: "https://example.org/two", .upToNextMinor(/* patch only */ from: "2.3.4")),
        .package(url: "https://example.org/three", /* supported */ "1.0.0"..<"2.0.0"),
        .package(url: "https://example.org/four" /* pinned */, .exact("1.1.0"))
      ])
    SWIFT

    deps = described_class.analyse_contents("Package.swift", manifest)[:dependencies]
    expect(deps.to_h { |dep| [dep.name, dep.requirement] }).to eq({
      "example.org/one" => ">= 1.2.3, < 2.0.0",
      "example.org/two" => ">= 2.3.4, < 2.4.0",
      "example.org/three" => ">= 1.0.0, < 2.0.0",
      "example.org/four" => "= 1.1.0",
    })
  end

  it "parses dependencies from Package.resolved" do
    expect(described_class.analyse_contents("Package.resolved", load_fixture("Package.resolved"))).to eq({
      platform: "swiftpm",
      path: "Package.resolved",
      dependencies: [
        Bibliothecary::Dependency.new(platform: "swiftpm", name: "github.com/jpsim/Yams", requirement: "5.0.1", type: "runtime", source: "Package.resolved"),
      ],
      kind: "lockfile",
      project_name: nil,
      success: true,
    })
  end

  it "parses dependencies from Package.resolved in version 2 format" do
    expect(described_class.analyse_contents("Package.resolved", load_fixture("Package.resolved.2"))).to eq({
      platform: "swiftpm",
      path: "Package.resolved",
      dependencies: [
        Bibliothecary::Dependency.new(platform: "swiftpm", name: "github.com/krzyzanowskim/CryptoSwift", requirement: "1.6.0", type: "runtime", source: "Package.resolved"),
        Bibliothecary::Dependency.new(platform: "swiftpm", name: "github.com/apple/swift-docc-plugin", requirement: "1.0.0", type: "runtime", source: "Package.resolved"),
      ],
      kind: "lockfile",
      project_name: nil,
      success: true,
    })
  end

  it "reads registry pins alongside source control pins in Package.resolved v3" do
    result = described_class.analyse_contents("Package.resolved", load_fixture("Package.resolved.3"))

    expect(result[:dependencies].map { |dep| [dep.name, dep.requirement] }).to eq([
      ["github.com/1024jp/GzipSwift", "5.2.0"],
      ["apple.swift-service-context", "1.3.0"],
      ["github.com/tuist/snapshots", "0.1.0"],
    ])
  end

  it "matches valid manifest filepaths" do
    expect(described_class.match?("Package.swift")).to be_truthy
    expect(described_class.match?("Package.resolved")).to be_truthy
  end
end
