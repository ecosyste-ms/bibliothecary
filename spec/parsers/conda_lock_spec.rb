# frozen_string_literal: true

require "spec_helper"

describe "conda discovery and parsing" do
  it "pairs the environment with the lock and excludes pip packages" do
    entries = [
      ["environment.yml", -> { File.read(fixture_path("environment.yml")) }],
      ["conda-lock.yml", -> { File.read(fixture_path("git-pkgs/conda/conda-lock.yml")) }]
    ]
    lock = Bibliothecary.analyse_entries(entries).find { |m| m[:kind] == "lockfile" }
    expect(lock[:related_paths]).to eq(["environment.yml"])
    expect(lock[:dependencies].map(&:name)).not_to include("requests", "black")
    expect(lock[:dependencies].first).to have_attributes(name: "python", requirement: "3.11.0", integrity: /\Asha256-abcdef/)
  end

  it "collapses repeated pins across platforms and retains distinct versions" do
    yaml = <<~YAML
      package:
        - {name: pytest, category: dev, platform: linux-64, version: 8.1.0, hash: {md5: abc}}
        - {name: pytest, category: dev, platform: osx-64, version: 8.1.0, hash: {md5: abc}}
        - {name: pytest, category: dev, platform: win-64, version: 8.0.0}
    YAML
    deps = Bibliothecary.analyse_file("conda-lock.yml", yaml).first[:dependencies]
    expect(deps.map(&:requirement)).to eq(%w[8.1.0 8.0.0])
    expect(deps.first).to have_attributes(type: "development", integrity: "md5-abc")
  end
end
