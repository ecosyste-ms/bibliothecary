# frozen_string_literal: true

require "spec_helper"

describe Bibliothecary::Parsers::Cargo do
  it "has a platform name" do
    expect(described_class.platform_name).to eq("cargo")
  end

  it "parses dependencies from Cargo.toml" do
    expect(described_class.analyse_contents("Cargo.toml", load_fixture("Cargo.toml"))).to eq({
                                                                                               platform: "cargo",
                                                                                               path: "Cargo.toml",
                                                                                               project_name: nil,
                                                                                               dependencies: [
        Bibliothecary::Dependency.new(platform: "cargo", name: "local_crate", requirement: "*", type: "runtime", local: true, source: "Cargo.toml"),
        Bibliothecary::Dependency.new(platform: "cargo", name: "rustc-serialize", requirement: "*", type: "runtime", source: "Cargo.toml"),
        Bibliothecary::Dependency.new(platform: "cargo", name: "regex", requirement: "*", type: "runtime", source: "Cargo.toml"),
        Bibliothecary::Dependency.new(platform: "cargo", name: "tempdir", requirement: "0.3", type: "development", source: "Cargo.toml"),
      ],
                                                                                               kind: "manifest",
                                                                                               success: true,
                                                                                             })
  end

  it "parses a Cargo.toml without dev-dependencies" do
    cargo_toml = <<~TOML
      [package]
      name = "demo"

      [dependencies]
      serde = "1.0"
    TOML

    expect(described_class.parse_manifest(cargo_toml, options: { filename: "Cargo.toml" }).dependencies).to eq([
      Bibliothecary::Dependency.new(platform: "cargo", name: "serde", requirement: "1.0", type: "runtime", source: "Cargo.toml"),
    ])
  end

  it "parses a Cargo.toml without runtime dependencies" do
    cargo_toml = <<~TOML
      [package]
      name = "demo"

      [dev-dependencies]
      tempfile = "3"
    TOML

    expect(described_class.parse_manifest(cargo_toml, options: { filename: "Cargo.toml" }).dependencies).to eq([
      Bibliothecary::Dependency.new(platform: "cargo", name: "tempfile", requirement: "3", type: "development", source: "Cargo.toml"),
    ])
  end

  it "parses a Cargo.toml without dependency tables" do
    cargo_toml = <<~TOML
      [package]
      name = "demo"
    TOML

    expect(described_class.parse_manifest(cargo_toml).dependencies).to eq([])
  end


  it "keeps Cargo dependencies without an explicit version" do
    manifest = <<~TOML
      [package]
      name = "demo-service"
      version = "0.1.0"

      [dependencies]
      regex = { git = "https://github.com/rust-lang/regex.git", optional = true }
      shared = { workspace = true }
      renamed = { package = "actual-package", git = "https://example.com/actual-package.git" }
    TOML

    dependencies = described_class.parse_manifest(manifest).dependencies

    expect(dependencies.map { |dependency| [dependency.name, dependency.requirement, dependency.original_name] }).to eq([
      ["regex", "*", nil],
      ["shared", "*", nil],
      ["actual-package", "*", "renamed"],
    ])
    expect(dependencies.find { |dependency| dependency.name == "regex" }.optional).to eq(true)
  end

  it "parses build and target-specific dependency tables" do
    cargo_toml = <<~TOML
      [package]
      name = "demo"

      [dependencies]
      serde = "1.0"

      [build-dependencies]
      cc = "1.0"

      [target.'cfg(windows)'.dependencies]
      windows-sys = "0.52"

      [target.'cfg(unix)'.dev-dependencies]
      tempfile = "3"

      [target.x86_64-unknown-linux-gnu.build-dependencies]
      pkg-config = "0.3"
    TOML

    expect(described_class.parse_manifest(cargo_toml, options: { filename: "Cargo.toml" }).dependencies).to eq([
      Bibliothecary::Dependency.new(platform: "cargo", name: "serde", requirement: "1.0", type: "runtime", source: "Cargo.toml"),
      Bibliothecary::Dependency.new(platform: "cargo", name: "cc", requirement: "1.0", type: "build", source: "Cargo.toml"),
      Bibliothecary::Dependency.new(platform: "cargo", name: "windows-sys", requirement: "0.52", type: "runtime", source: "Cargo.toml"),
      Bibliothecary::Dependency.new(platform: "cargo", name: "tempfile", requirement: "3", type: "development", source: "Cargo.toml"),
      Bibliothecary::Dependency.new(platform: "cargo", name: "pkg-config", requirement: "0.3", type: "build", source: "Cargo.toml"),
    ])
  end

  it "parses dependencies from Cargo.lock" do
    result = described_class.analyse_contents("Cargo.lock", load_fixture("Cargo.lock"))
    expect(result).to include({
                                platform: "cargo",
                                path: "Cargo.lock",
                                project_name: nil,
                                kind: "lockfile",
                                success: true,
                              })
    expect(result[:dependencies].length).to eq(16)
    # Spot check dependencies with integrity
    expect(result[:dependencies]).to include(
      Bibliothecary::Dependency.new(platform: "cargo", name: "aho-corasick", requirement: "0.7.18", type: "runtime", source: "Cargo.lock", integrity: "sha256=1e37cfd5e7657ada45f742d6e99ca5788580b5c529dc78faf11ece6dc702656f"),
      Bibliothecary::Dependency.new(platform: "cargo", name: "regex", requirement: "1.6.0", type: "runtime", source: "Cargo.lock", integrity: "sha256=4c4eb3267174b8c6c2f654116623910a0fef09c4753f8dd83db29c48a0df988b"),
      Bibliothecary::Dependency.new(platform: "cargo", name: "winapi", requirement: "0.3.9", type: "runtime", source: "Cargo.lock", integrity: "sha256=5c839a674fcd7a98952e593242ea400abe93992746761e38641405d28b00f419")
    )
  end

  it "matches valid manifest filepaths" do
    expect(described_class.match?("Cargo.toml")).to be_truthy
    expect(described_class.match?("Cargo.lock")).to be_truthy
  end
end
