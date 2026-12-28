# frozen_string_literal: true

require "spec_helper"

describe "gitmodules discovery and parsing" do
  it "uses remote coordinates for HTTPS and SSH and the checkout path for relative sources" do
    result = Bibliothecary.analyse_file(".gitmodules", load_fixture("git-pkgs/git/.gitmodules")).first
    deps = result[:dependencies]
    expect(deps.map(&:name)).to eq(%w[github.com/example/foo github.com/example/bar gitlab.com/example/baz deps/sibling])
    expect(deps[2].requirement).to eq("main")
    expect(deps.last.local).to be(true)
  end

  it "keeps quoted branch names and omits credentials, query strings and unrelated sections" do
    config = <<~CONFIG
      [submodule "a"]
        url = "https://user:pass@example.org/lib/a.git?token=abc" ; comment
        branch = "fix#1" # comment
      [remote "origin"]
        url = https://example.org/other
    CONFIG
    dep = Bibliothecary.analyse_file("app/.gitmodules", config).first[:dependencies].first
    expect([dep.name, dep.requirement, dep.source]).to eq(["example.org/lib/a", "fix#1", "app/.gitmodules"])
  end
end
