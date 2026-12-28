# frozen_string_literal: true

require "spec_helper"

describe "pre-commit discovery and parsing" do
  it "returns each external repository once per declaration regardless of hook count" do
    path = ".pre-commit-config.yaml"
    result = Bibliothecary.analyse_file(path, load_fixture("git-pkgs/pre-commit/#{path}")).first
    expect(result[:platform]).to eq("pre-commit")
    deps = result[:dependencies]
    expect(deps.size).to eq(4)
    expect(deps.first.name).to eq("github.com/pre-commit/pre-commit-hooks")
    expect(deps.first.requirement).to eq("v4.5.0")
    expect(deps.map(&:type).uniq).to eq(["development"])
  end

  it "skips builtin, local and meta repositories in prek.toml" do
    deps = Bibliothecary.analyse_file("prek.toml", load_fixture("git-pkgs/pre-commit/prek.toml")).first[:dependencies]
    expect(deps.map(&:name)).to eq(%w[github.com/crate-ci/typos github.com/executablebooks/mdformat gitlab.com/pycqa/flake8])
  end

  it "discards credentials and query parameters" do
    yaml = "- repo: https://user:pass@example.org/hooks?token=secret\n  rev: main"
    dep = Bibliothecary.analyse_file(".pre-commit-config.yaml", yaml).first[:dependencies].first
    expect(dep.name).to eq("example.org/hooks")
  end
end
